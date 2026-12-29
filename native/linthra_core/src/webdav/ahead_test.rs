use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize};

use super::super::client::{Account, Client};
use super::super::path::DavPath;
use super::super::running::{Running, Server};
use super::super::stream::{Hint, Streams};
use super::*;

const SECOND: Duration = Duration::from_secs(1);

/// A server whose connection has a speed.
struct Nas {
    port: u16,
    size: usize,
    /// In bytes a millisecond. 0 is as fast as it goes.
    speed: Arc<AtomicU64>,
    /// Hangs up after this many bytes of each answer.
    cuts_after: Arc<AtomicUsize>,
    version: Arc<AtomicUsize>,
    is_off: Arc<AtomicBool>,
    /// What was asked for, as `name from`.
    asked: Arc<Mutex<Vec<String>>>,
    sent: Arc<AtomicU64>,
    folder: PathBuf,
}

/// The byte at `at` of the song `name`: no two parts alike.
fn byte(name: &str, version: usize, at: usize) -> u8 {
    let mixed = (at / 4) as u32 ^ (name.len() as u32) << 28 ^ (version as u32) << 24;
    mixed.wrapping_mul(2_654_435_761).to_be_bytes()[at % 4]
}

fn bytes(name: &str, version: usize, from: usize, end: usize) -> Vec<u8> {
    (from..end).map(|at| byte(name, version, at)).collect()
}

impl Nas {
    fn new(size: usize, speed: u64) -> Self {
        static LAST: AtomicU64 = AtomicU64::new(0);
        let name = format!(
            "linthra-ahead-{}-{}",
            std::process::id(),
            LAST.fetch_add(1, Ordering::Relaxed)
        );
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let nas = Nas {
            port: listener.local_addr().unwrap().port(),
            size,
            speed: Arc::new(AtomicU64::new(speed)),
            cuts_after: Arc::new(AtomicUsize::new(usize::MAX)),
            version: Arc::default(),
            is_off: Arc::default(),
            asked: Arc::default(),
            sent: Arc::default(),
            folder: std::env::temp_dir().join(name),
        };
        let shared = Arc::new(nas.share());
        std::thread::spawn(move || {
            for socket in listener.incoming().flatten() {
                let nas = Arc::clone(&shared);
                std::thread::spawn(move || nas.answer(socket));
            }
        });
        nas
    }

    fn share(&self) -> Self {
        Nas {
            port: self.port,
            size: self.size,
            speed: Arc::clone(&self.speed),
            cuts_after: Arc::clone(&self.cuts_after),
            version: Arc::clone(&self.version),
            is_off: Arc::clone(&self.is_off),
            asked: Arc::clone(&self.asked),
            sent: Arc::clone(&self.sent),
            folder: PathBuf::new(),
        }
    }

    fn answer(&self, mut socket: TcpStream) -> io::Result<()> {
        let mut lines = BufReader::new(socket.try_clone()?).lines();
        let line = lines.next().unwrap()?;
        let name = line.split([' ', '/']).nth(3).unwrap().to_owned();
        let mut from = 0;
        for line in lines {
            let line = line?.to_ascii_lowercase();
            if line.is_empty() {
                break;
            }
            if let Some(range) = line.strip_prefix("range: bytes=") {
                from = range.split('-').next().unwrap().parse().unwrap();
            }
        }
        if self.is_off.load(Ordering::SeqCst) {
            return Ok(());
        }
        lock(&self.asked).push(format!("{name} {from}"));
        let version = self.version.load(Ordering::SeqCst);
        write!(
            socket,
            "HTTP/1.1 206 Partial Content\r\nETag: \"{version}\"\r\nConnection: close\r\n\
             Content-Range: bytes {from}-{}/{size}\r\nContent-Length: {}\r\n\r\n",
            self.size - 1,
            self.size - from,
            size = self.size
        )?;
        let cut = self.cuts_after.load(Ordering::SeqCst).saturating_add(from);
        let end = self.size.min(cut);
        let (since, mut sent) = (Instant::now(), 0);
        while from < end && !self.is_off.load(Ordering::SeqCst) {
            let speed = self.speed.load(Ordering::SeqCst);
            let most = if speed == 0 { 65_536 } else { 2048 };
            let next = end.min(from + most);
            socket.write_all(&bytes(&name, version, from, next))?;
            self.sent.fetch_add((next - from) as u64, Ordering::SeqCst);
            sent += (next - from) as u64;
            from = next;
            if let Some(due) = (sent * 1000).checked_div(speed) {
                let due = Duration::from_micros(due);
                std::thread::sleep(due.saturating_sub(since.elapsed()));
            }
        }
        Ok(())
    }

    fn account(&self) -> Account {
        Account {
            address: format!("http://127.0.0.1:{}/dav", self.port),
            login: None,
            allow_cleartext: true,
            pinned_certificate: None,
        }
    }

    fn hint(&self, seconds: u64) -> Hint {
        Hint {
            duration: Some(Duration::from_secs(seconds)),
            folder: Some(self.folder.clone()),
        }
    }

    fn streams(&self) -> (Streams, Arc<AtomicBool>) {
        let client = Client::new(self.account());
        let is_behind = Arc::new(AtomicBool::new(false));
        let streams = Streams::start(Arc::new(client.unwrap()), Arc::clone(&is_behind));
        (streams.unwrap(), is_behind)
    }

    /// Opens the song `name` that plays for `seconds`.
    fn open(&self, streams: &Streams, name: &str, seconds: u64) -> String {
        let path = DavPath::parse(name).unwrap();
        streams.open(&path, &self.hint(seconds)).unwrap()
    }

    fn asked(&self) -> Vec<String> {
        lock(&self.asked).clone()
    }

    fn sent(&self) -> u64 {
        self.sent.load(Ordering::SeqCst)
    }
}

impl Drop for Nas {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.folder);
    }
}

/// A player that reads the song at an address, as far as it is told to.
struct Player(TcpStream);

impl Player {
    fn new(url: &str, from: usize) -> Self {
        let (address, target) = url
            .strip_prefix("http://")
            .unwrap()
            .split_once('/')
            .unwrap();
        let mut socket = TcpStream::connect(address).unwrap();
        socket.set_read_timeout(Some(SECOND * 20)).unwrap();
        write!(
            socket,
            "GET /{target} HTTP/1.1\r\nHost: x\r\nRange: bytes={from}-\r\n\r\n"
        )
        .unwrap();
        let mut head = Vec::new();
        while !head.ends_with(b"\r\n\r\n") {
            let mut byte = [0];
            socket.read_exact(&mut byte).unwrap();
            head.push(byte[0]);
        }
        assert!(head.starts_with(b"HTTP/1.1 206 "));
        Player(socket)
    }

    fn take(&mut self, count: usize) -> Vec<u8> {
        let mut taken = vec![0; count];
        self.0.read_exact(&mut taken).unwrap();
        taken
    }

    fn rest(&mut self) -> Vec<u8> {
        let mut rest = Vec::new();
        let _ = self.0.read_to_end(&mut rest);
        rest
    }

    /// How much of it comes in the next `time`.
    fn comes_in(&mut self, time: Duration) -> usize {
        let (since, mut came) = (Instant::now(), 0);
        let mut buffer = [0; 65_536];
        while let Some(left) = time.checked_sub(since.elapsed()).filter(|t| !t.is_zero()) {
            self.0.set_read_timeout(Some(left)).unwrap();
            match self.0.read(&mut buffer) {
                Ok(0) | Err(_) => break,
                Ok(read) => came += read,
            }
        }
        self.0.set_read_timeout(Some(SECOND * 20)).unwrap();
        came
    }
}

fn until(what: &str, is_so: impl Fn() -> bool) {
    let since = Instant::now();
    while !is_so() {
        assert!(since.elapsed() < SECOND * 20, "{what}");
        std::thread::sleep(Duration::from_millis(5));
    }
}

#[test]
fn a_song_that_is_here_is_not_fetched_again() {
    let nas = Nas::new(500_000, 0);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    assert_eq!(Player::new(&url, 0).rest(), bytes("a", 0, 0, 500_000));
    // Again, a seek in it, and with the server gone.
    nas.is_off.store(true, Ordering::SeqCst);
    assert_eq!(nas.open(&streams, "a", 10), url);
    assert_eq!(Player::new(&url, 0).rest(), bytes("a", 0, 0, 500_000));
    let part = Player::new(&url, 123_457).rest();
    assert_eq!(part, bytes("a", 0, 123_457, 500_000));
    assert_eq!(nas.asked(), ["a 0"]);
    // Nothing in the folder tells what played.
    assert_eq!(fs::read_dir(&nas.folder).unwrap().count(), 0);
}

#[test]
fn a_slow_song_goes_on_arriving_while_it_is_paused() {
    let nas = Nas::new(1_200_000, 600);
    let (streams, is_behind) = nas.streams();
    // Played at 1200 bytes a millisecond: twice what comes.
    let url = nas.open(&streams, "a", 1);
    let mut player = Player::new(&url, 0);
    let start = player.take(100_000);
    until("falls behind", || is_behind.load(Ordering::Relaxed));
    // It takes no more, and the rest comes.
    until("all of it is here", || nas.sent() == 1_200_000);
    until("is behind no more", || !is_behind.load(Ordering::Relaxed));
    nas.is_off.store(true, Ordering::SeqCst);
    let song = [start, player.rest()].concat();
    assert!(song == bytes("a", 0, 0, 1_200_000));
    assert_eq!(nas.asked(), ["a 0"]);
}

#[test]
fn a_fast_connection_is_not_filled_for_a_song_that_is_skipped() {
    let nas = Nas::new(40_000_000, 0);
    let (streams, is_behind) = nas.streams();
    let url = nas.open(&streams, "a", 400);
    let mut player = Player::new(&url, 0);
    player.take(100_000);
    std::thread::sleep(SECOND);
    // What it is ahead, and what is on its way in sockets.
    assert!(nas.sent() < 25_000_000, "{}", nas.sent());
    assert!(!is_behind.load(Ordering::Relaxed));
    // The next song isn't fetched ahead either.
    nas.open(&streams, "bb", 400);
    let sent = nas.sent();
    drop(player);
    std::thread::sleep(SECOND / 2);
    assert!(nas.sent() < sent + 12_000_000);
}

#[test]
fn a_player_that_ran_dry_goes_on_once_that_is_worth_it() {
    // A song of 6 seconds that takes 8 to come.
    let nas = Nas::new(600_000, 75);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 6);
    streams.playback(true);
    let since = Instant::now();
    let mut player = Player::new(&url, 0);
    let first = player.comes_in(SECOND * 2);
    assert!((1..=20_000).contains(&first), "{first}");
    // Then all there is at once, enough to play through.
    player.take(150_000 - first);
    let waited = since.elapsed();
    assert!((SECOND * 2..SECOND * 5).contains(&waited), "{waited:?}");
    streams.playback(false);
    let rest = player.rest();
    assert!(rest == bytes("a", 0, 150_000, 600_000));
}

#[test]
fn a_connection_that_keeps_up_makes_nobody_wait() {
    let nas = Nas::new(3_000_000, 2000);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 30);
    streams.playback(true);
    let since = Instant::now();
    Player::new(&url, 0).take(150_000);
    assert!(since.elapsed() < SECOND, "{:?}", since.elapsed());
}

#[test]
fn where_the_player_goes_comes_first() {
    let nas = Nas::new(900_000, 300);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 2);
    let mut start = Player::new(&url, 0);
    start.take(60_000);
    drop(start);
    let mut end = Player::new(&url, 700_000);
    let since = Instant::now();
    assert!(end.take(50_000) == bytes("a", 0, 700_000, 750_000));
    assert!(since.elapsed() < SECOND, "{:?}", since.elapsed());
    drop(end);
    // Back where it was, what is missing in between is fetched, once.
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 900_000));
    assert!(nas.sent() < 1_150_000, "{}", nas.sent());
}

#[test]
fn the_next_song_gets_a_head_start_on_a_slow_connection() {
    let nas = Nas::new(1_000_000, 600);
    let (streams, is_behind) = nas.streams();
    let first = nas.open(&streams, "a", 1);
    let mut playing = Player::new(&first, 0);
    playing.take(1000);
    let next = nas.open(&streams, "bb", 1);
    // Nothing of it while the one that plays has yet to come.
    until("falls behind", || is_behind.load(Ordering::Relaxed));
    assert_eq!(lock(&streams.ahead().0.state).songs[1].until(0), 0);
    until("both are here", || nas.sent() == 2_000_000);
    nas.is_off.store(true, Ordering::SeqCst);
    assert!(playing.rest() == bytes("a", 0, 1000, 1_000_000));
    until("it is kept", || {
        Player::new(&next, 999_999).rest().len() == 1
    });
    assert!(Player::new(&next, 0).rest() == bytes("bb", 0, 0, 1_000_000));
}

#[test]
fn a_song_that_was_left_is_not_fetched_on() {
    let nas = Nas::new(5_000_000, 200);
    let (streams, _) = nas.streams();
    let first = nas.open(&streams, "a", 5);
    let next = nas.open(&streams, "bb", 5);
    let mut left = Player::new(&first, 0);
    left.take(50_000);
    let mut playing = Player::new(&next, 0);
    playing.take(1000);
    // Two at once would each have half: here one has all of it.
    std::thread::sleep(SECOND / 2);
    let sent = nas.sent();
    playing.take(200_000);
    assert!(nas.sent() - sent < 450_000, "{}", nas.sent() - sent);
}

#[test]
fn what_the_player_does_reaches_songs_and_scans() {
    let nas = Nas::new(900_000, 300);
    let held = Arc::new(Server::new(nas.account()));
    let nobody = || String::new();
    let scan = Running::new(Arc::clone(&held), nobody(), nobody(), nobody());
    assert!(scan.control.turn(1));
    // It waits from before there was anything to listen to.
    held.playback(true);
    let path = DavPath::parse("a").unwrap();
    let url = held.open_song(&path, false, &nas.hint(1)).unwrap().unwrap();
    let mut player = Player::new(&url, 0);
    assert_eq!(player.comes_in(SECOND / 2), 0);
    until("scans make room", || !scan.control.turn(1));
    held.playback(false);
    assert!(player.rest() == bytes("a", 0, 0, 900_000));
    until("scans go on", || scan.control.turn(1));
}

#[test]
fn a_transfer_that_breaks_goes_on() {
    let nas = Nas::new(1_000_000, 0);
    nas.cuts_after.store(300_000, Ordering::SeqCst);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 1_000_000));
    assert_eq!(nas.asked(), ["a 0", "a 300000", "a 600000", "a 900000"]);
}

#[test]
fn a_server_that_came_back_is_asked_again() {
    let nas = Nas::new(900_000, 300);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    let mut player = Player::new(&url, 0);
    player.take(10_000);
    nas.is_off.store(true, Ordering::SeqCst);
    // Short of the end, for the player to know that it isn't.
    let here = 10_000 + player.rest().len();
    assert!(here < 900_000);
    nas.is_off.store(false, Ordering::SeqCst);
    assert!(Player::new(&url, 5000).rest() == bytes("a", 0, 5000, 900_000));
    // Only for what was missing.
    assert_eq!(nas.asked(), ["a 0".to_owned(), format!("a {here}")]);
}

#[test]
fn a_song_that_changed_is_never_mixed_with_the_old_one() {
    let nas = Nas::new(1_000_000, 0);
    nas.cuts_after.store(300_000, Ordering::SeqCst);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    nas.version.store(1, Ordering::SeqCst);
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 300_000));
    nas.cuts_after.store(usize::MAX, Ordering::SeqCst);
    assert_eq!(nas.open(&streams, "a", 10), url);
    assert!(Player::new(&url, 0).rest() == bytes("a", 1, 0, 1_000_000));
}

#[test]
fn nothing_is_fetched_once_the_server_was_left() {
    let nas = Nas::new(3_000_000, 100);
    let (streams, is_behind) = nas.streams();
    let url = nas.open(&streams, "a", 3);
    let mut player = Player::new(&url, 0);
    player.take(100_000);
    streams.close();
    assert!(player.rest().len() < 200_000);
    assert!(!is_behind.load(Ordering::Relaxed));
    std::thread::sleep(SECOND / 5);
    let sent = nas.sent();
    std::thread::sleep(SECOND / 2);
    assert_eq!(nas.sent(), sent);
    // Neither is a song that was being opened just then.
    nas.open(&streams, "bb", 3);
    assert!(streams.ahead().facts(1).is_none());
}

#[test]
fn a_device_without_room_still_plays() {
    let nas = Nas::new(500_000, 0);
    // There is no folder here, and never will be.
    fs::write(&nas.folder, "").unwrap();
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 500_000));
    fs::remove_file(&nas.folder).unwrap();
}

/// A song of which `here` came, without anyone fetching it.
fn kept(id: u64, size: u64, here: u64, played: f64) -> Kept {
    let client = Client::new(Account {
        address: "http://127.0.0.1:9/dav".into(),
        login: None,
        allow_cleartext: true,
        pinned_certificate: None,
    });
    let path = DavPath::parse("a").unwrap();
    let mut song = Kept {
        id,
        file: Arc::new(File::open("/dev/null").unwrap()),
        facts: Facts::default(),
        size,
        have: Vec::new(),
        played: Some(played),
        flow: None,
        source: Source::new(Arc::new(client.unwrap()), path),
        checked: Instant::now(),
        at: 0,
        was_read: false,
        failed: None,
    };
    if here > 0 {
        song.add(0, here);
    }
    song
}

fn rate(rate: f64) -> Rate {
    Rate {
        bytes: rate * 5000.0,
        time: 5000.0,
        largest: 0.0,
        waiting: None,
    }
}

/// `song` as it plays from the start, at a connection of `speed`.
fn playing(song: Kept, speed: f64) -> Ahead {
    let ahead = Ahead::new(Arc::default());
    {
        let mut state = lock(&ahead.0.state);
        state.rate = rate(speed);
        state.songs.push(song);
    }
    ahead
}

#[test]
fn nobody_waits_longer_than_a_player_stands() {
    let ahead = playing(kept(1, 4_000_000, 100_000, 40.0), 20.0);
    let reading = ahead.read(1, 0, 4_000_000).unwrap();
    ahead.playback(true);
    let allowed = |waited: u64| {
        let mut state = lock(&ahead.0.state);
        let hold = state.hold.as_mut().unwrap();
        hold.since = Instant::now() - Duration::from_secs(waited);
        let allowed = state.allowance(0);
        state.hold.as_mut().unwrap().is_over = false;
        allowed
    };
    // A little each second, for the player to know that it goes on.
    assert_eq!(allowed(0), 0);
    assert_eq!(allowed(1), 2000);
    assert_eq!(allowed(14), 28_000);
    assert_eq!(allowed(15), 100_000);
    // Once it played it is given longer, and a seek takes that back.
    lock(&ahead.0.state).readers[0].at = 10_000;
    ahead.playback(false);
    ahead.playback(true);
    assert!(allowed(24) < 60_000);
    assert_eq!(allowed(25), 90_000);
    drop(reading);
    let _reading = ahead.read(1, 50_000, 4_000_000).unwrap();
    assert_eq!(allowed(15), 50_000);
}

#[test]
fn only_a_slow_connection_reads_on_to_the_end() {
    let (size, here) = (40_000_000, AHEAD);
    for (speed, wanted) in [(50.0, Want::From(here)), (70.0, Want::Later)] {
        let ahead = playing(kept(1, size, here, 40.0), speed);
        let _reading = ahead.read(1, 0, size).unwrap();
        assert_eq!(lock(&ahead.0.state).wanted(1), wanted, "{speed}");
    }
    // The next bytes are wanted from any.
    let ahead = playing(kept(1, size, here - 1, 40.0), 70.0);
    let _reading = ahead.read(1, 0, size).unwrap();
    assert_eq!(lock(&ahead.0.state).wanted(1), Want::From(here - 1));
}

#[test]
fn the_next_song_waits_for_all_of_the_one_that_plays() {
    let size = 4_000_000;
    for (here, speed, wanted) in [
        (size, 30.0, Want::From(0)),
        // The one that plays needs the connection.
        (size - 1, 30.0, Want::Nothing),
        // It needs no head start.
        (size, 90.0, Want::Nothing),
    ] {
        let ahead = playing(kept(1, size, here, 40.0), speed);
        let _reading = ahead.read(1, 0, size).unwrap();
        let mut state = lock(&ahead.0.state);
        state.songs.push(kept(2, size, 0, 40.0));
        assert_eq!(state.wanted(2), wanted, "{here} {speed}");
        // Of two that were opened, the last is the next.
        state.songs.push(kept(3, size, 0, 40.0));
        assert_eq!(state.wanted(2), Want::Nothing);
    }
}

/// libmpv opens the next song once it has all of this one, and doesn't ask for
/// it again when its turn comes.
#[test]
fn going_back_in_a_song_doesnt_stop_the_next_one() {
    let ahead = playing(kept(1, 1000, 1000, 1.0), 1.0);
    lock(&ahead.0.state).songs.push(kept(2, 1000, 0, 1.0));
    let _first = ahead.read(1, 0, 1000).unwrap();
    let _next = ahead.read(2, 0, 1000).unwrap();
    let _back = ahead.read(1, 200, 1000).unwrap();
    ahead.playback(true);
    let mut state = lock(&ahead.0.state);
    assert_eq!(state.current, Some(2));
    assert_eq!(state.wanted(2), Want::From(0));
    // What is here is there for whoever goes back.
    assert_eq!(state.allowance(2), 800);
}

/// One that is skipped may let go only a while after the next is asked for.
#[test]
fn a_skipped_song_makes_way() {
    let ahead = playing(kept(1, 1000, 500, 1.0), 1.0);
    lock(&ahead.0.state).songs.push(kept(2, 1000, 0, 1.0));
    let _skipped = ahead.read(1, 0, 1000).unwrap();
    ahead.playback(true);
    let _next = ahead.read(2, 0, 1000).unwrap();
    let state = lock(&ahead.0.state);
    assert_eq!(state.current, Some(2));
    assert_eq!(state.wanted(2), Want::From(0));
    assert_eq!(state.hold.as_ref().unwrap().most, WAIT_TO_START);
}

#[test]
fn whoever_has_nothing_to_play_comes_first() {
    let ahead = playing(kept(1, 1000, 100, 1.0), 1.0);
    lock(&ahead.0.state).songs[0].add(900, 1000);
    // MP4 files are read at both ends.
    let _start = ahead.read(1, 100, 1000).unwrap();
    let _end = ahead.read(1, 900, 1000).unwrap();
    assert_eq!(lock(&ahead.0.state).wanted(1), Want::From(100));
}

#[test]
fn a_seek_never_lands_in_another_file() {
    let nas = Nas::new(900_000, 300);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 2);
    let mut start = Player::new(&url, 0);
    start.take(10_000);
    nas.version.store(1, Ordering::SeqCst);
    assert_eq!(Player::new(&url, 700_000).rest(), []);
    // Asked again, it is the new one from here on.
    assert!(Player::new(&url, 700_000).rest() == bytes("a", 1, 700_000, 900_000));
}

#[test]
fn a_song_the_player_never_came_for_holds_no_connection() {
    let nas = Nas::new(100_000, 0);
    let (streams, _) = nas.streams();
    let url = nas.open(&streams, "a", 10);
    nas.open(&streams, "bb", 10);
    let holds: Vec<bool> = lock(&streams.ahead().0.state)
        .songs
        .iter()
        .map(|song| song.flow.is_some())
        .collect();
    assert_eq!(holds, [false, true]);
    // It plays all the same.
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 100_000));
}

#[test]
fn what_is_enough_depends_on_the_connection() {
    // 100 seconds at 40 bytes a millisecond.
    for (speed, here, is_enough) in [
        // Half of what is needed: about half has to be here.
        (20.0, 2_050_000, false),
        (20.0, 2_150_000, true),
        (4.0, 3_600_000, false),
        (4.0, 3_650_000, true),
        // Two seconds are enough when more comes than is played.
        (60.0, 70_000, false),
        (60.0, 80_000, true),
        // All there is always is.
        (0.1, 4_000_000, true),
    ] {
        let song = kept(1, 4_000_000, here, 40.0);
        assert_eq!(song.is_enough(0, &rate(speed)), is_enough, "{speed} {here}");
    }
    assert!(kept(1, 4_000_000, 400_000, 40.0).is_enough(0, &Rate::default()));
    assert!(!kept(1, 4_000_000, 399_999, 40.0).is_enough(0, &Rate::default()));
}

#[test]
fn a_song_there_is_no_room_for_is_let_go() {
    let nas = Nas::new(500_000, 0);
    let (streams, _) = nas.streams();
    nas.open(&streams, "a", 10);
    let ahead = streams.ahead();
    // One that can't be written to.
    let file = Arc::new(File::open("/dev/null").unwrap());
    {
        let mut state = lock(&ahead.0.state);
        let song = &mut state.songs[0];
        song.file = Arc::clone(&file);
    }
    let shared = Arc::clone(&ahead.0);
    std::thread::spawn(move || fetch(&shared, 0, &file));
    let mut reading = Vec::new();
    let read = ahead.read(0, 0, 500_000).unwrap();
    assert!(read.read_on(&mut [0; 100], || false).is_err());
    reading.push(read);
    // From now on songs are passed on.
    let url = nas.open(&streams, "a", 10);
    assert!(ahead.facts(0).is_none());
    assert!(Player::new(&url, 0).rest() == bytes("a", 0, 0, 500_000));
    let url = nas.open(&streams, "bb", 10);
    assert!(ahead.facts(1).is_none());
    assert!(Player::new(&url, 0).rest() == bytes("bb", 0, 0, 500_000));
}

#[test]
fn only_a_few_songs_are_kept_and_never_the_one_that_plays_let_go() {
    let nas = Nas::new(100_000, 0);
    let (streams, _) = nas.streams();
    let names = ["a", "bb", "ccc", "dddd", "eeeee", "ffffff"];
    let first = nas.open(&streams, names[0], 10);
    let mut playing = Player::new(&first, 0);
    playing.take(10);
    for name in &names[1..] {
        nas.open(&streams, name, 10);
    }
    let kept: Vec<u64> = lock(&streams.ahead().0.state)
        .songs
        .iter()
        .map(|s| s.id)
        .collect();
    assert_eq!(kept, [0, 3, 4, 5]);
    assert!(playing.rest() == bytes("a", 0, 10, 100_000));
}

#[test]
fn one_large_part_does_not_make_a_connection_fast() {
    // 13 bytes a millisecond, a few seconds of them at a time.
    let mut speed = Rate::default();
    let song = kept(1, 1_600_000, 420_000, 16.0);
    for _ in 0..20 {
        speed.add(43_440, Duration::from_millis(3300));
        assert!(!song.is_enough(0, &speed), "{:?}", speed.known());
    }
    assert!((12.5..13.5).contains(&speed.known().unwrap()));
    // Of the same that comes evenly, it is enough.
    let mut speed = Rate::default();
    for _ in 0..200 {
        speed.add(1448, Duration::from_millis(110));
    }
    assert!(song.is_enough(0, &speed));
}

#[test]
fn what_came_during_a_pause_is_no_speed() {
    let mut speed = rate(20.0);
    speed.pause();
    for _ in 0..20 {
        speed.add(65_536, Duration::ZERO);
    }
    speed.add(65_536, SECOND / 10);
    assert_eq!(speed.known(), Some(20.0));
    speed.add(20_000, SECOND);
    assert!((19.9..20.1).contains(&speed.known().unwrap()));
    // One that never has to be waited for is fast.
    speed.pause();
    for _ in 0..1000 {
        speed.add(65_536, Duration::from_micros(500));
    }
    assert!(speed.known().unwrap() > 5_000.0);
}

#[test]
fn parts_that_touch_become_one() {
    let mut song = kept(1, 100, 0, 1.0);
    for (from, to) in [(10, 20), (40, 50), (20, 30), (0, 5), (28, 41)] {
        song.add(from, to);
    }
    assert_eq!(song.have, [(0, 5), (10, 50)]);
    let ends = [0, 5, 7, 10, 49, 50].map(|at| song.until(at));
    assert_eq!(ends, [5, 5, 7, 50, 50, 50]);
}
