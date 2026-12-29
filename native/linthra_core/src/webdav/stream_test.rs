use std::io::BufRead;
use std::net::TcpListener;
use std::sync::atomic::{AtomicUsize, Ordering};

use super::super::client::{Account, Login};
use super::*;
use crate::cast::relay::{Kind, Relay};

/// How the server behind sends files.
#[derive(Clone, Default)]
struct Habits {
    /// Always sends the whole file, whatever part is asked for.
    whole: bool,
    /// Doesn't say how long a file is.
    no_length: bool,
    /// Hangs up after this many bytes of each answer.
    cuts_after: Option<usize>,
    /// Goes quiet after this many bytes, without hanging up.
    stalls_after: Option<usize>,
    /// Sends another file from the second answer on.
    changes: bool,
    /// The file gets longer with each answer, under the same ETag.
    grows: bool,
    /// Sends another part than it was asked for, and says so.
    wrong_part: bool,
    status: Option<&'static str>,
    page: bool,
    /// Written into every head.
    header: &'static str,
}

struct Server {
    port: u16,
    /// The `Range` of each request that had the password.
    asked: Arc<Mutex<Vec<Option<String>>>>,
    songs: Vec<u8>,
}

fn song() -> Vec<u8> {
    // No two parts alike, and nothing like a page.
    (0..300_000u32)
        .flat_map(|n| (n.wrapping_mul(2_654_435_761)).to_be_bytes())
        .collect()
}

impl Server {
    fn new(habits: Habits) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let asked: Arc<Mutex<Vec<Option<String>>>> = Arc::default();
        let (log, count) = (Arc::clone(&asked), Arc::new(AtomicUsize::new(0)));
        std::thread::spawn(move || {
            for socket in listener.incoming().flatten() {
                let (habits, log, count) = (habits.clone(), Arc::clone(&log), Arc::clone(&count));
                std::thread::spawn(move || {
                    let _ = answer(socket, &habits, &log, &count);
                });
            }
        });
        Server {
            port,
            asked,
            songs: song(),
        }
    }

    fn account(&self) -> Account {
        Account {
            address: format!("http://127.0.0.1:{}/dav", self.port),
            login: Some(Login {
                username: "alice".into(),
                password: "s3cret".into(),
            }),
            allow_cleartext: true,
            pinned_certificate: None,
        }
    }

    fn streams(&self) -> Streams {
        let client = Client::new(self.account()).unwrap();
        Streams::start(Arc::new(client), Arc::default()).unwrap()
    }

    fn asked(&self) -> Vec<Option<String>> {
        lock(&self.asked).clone()
    }
}

fn answer(
    mut socket: TcpStream,
    habits: &Habits,
    log: &Mutex<Vec<Option<String>>>,
    count: &AtomicUsize,
) -> io::Result<()> {
    let mut lines = io::BufReader::new(socket.try_clone()?).lines();
    let line = lines.next().unwrap()?;
    assert_eq!(line, "GET /dav/A%20B/01.FLAC HTTP/1.1");
    let (mut range, mut known) = (None, false);
    for line in lines {
        let line = line?;
        if line.is_empty() {
            break;
        }
        let (name, value) = line.split_once(": ").unwrap();
        match name.to_ascii_lowercase().as_str() {
            "range" => range = Some(value.to_owned()),
            "authorization" => known = value == "Basic YWxpY2U6czNjcmV0",
            _ => {}
        }
    }
    if !known {
        return socket.write_all(
            b"HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"x\"\r\n\
              Content-Length: 0\r\nConnection: close\r\n\r\n",
        );
    }
    lock(log).push(range.clone());
    if let Some(status) = habits.status {
        return write!(
            socket,
            "HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        );
    }
    if habits.page {
        return socket.write_all(
            b"HTTP/1.1 200 OK\r\nContent-Length: 14\r\nConnection: close\r\n\r\n <html></html>\n",
        );
    }
    let version = if habits.changes {
        count.fetch_add(1, Ordering::SeqCst)
    } else {
        0
    };
    let mut song = song();
    if habits.grows {
        song.resize(song.len() + count.fetch_add(1, Ordering::SeqCst), 0);
    }
    let part = range
        .filter(|_| !habits.whole)
        .and_then(|r| {
            let (from, to) = r.strip_prefix("bytes=")?.split_once('-')?;
            Some((from.parse::<usize>().ok()?, to.parse::<usize>().ok()))
        })
        .map(|(from, to)| (from, to.map_or(song.len(), |to| song.len().min(to + 1))));
    let mut head = format!(
        "ETag: \"{version}\"\r\nConnection: close\r\n{}",
        habits.header
    );
    let (status, bytes) = match part {
        Some((from, _)) if from >= song.len() => {
            head += &format!("Content-Range: bytes */{}\r\n", song.len());
            ("416 Range Not Satisfiable", &[][..])
        }
        Some((from, end)) => {
            let (from, end) = if habits.wrong_part {
                (7, 20)
            } else {
                (from, end)
            };
            let last = end - 1;
            head += &format!("Content-Range: bytes {from}-{last}/{}\r\n", song.len());
            ("206 Partial Content", &song[from..end])
        }
        None => ("200 OK", &song[..]),
    };
    if !habits.no_length {
        head += &format!("Content-Length: {}\r\n", bytes.len());
    }
    socket.write_all(format!("HTTP/1.1 {status}\r\n{head}\r\n").as_bytes())?;
    let sent = habits
        .cuts_after
        .map_or(bytes.len(), |n| n.min(bytes.len()));
    if let Some(sent) = habits.stalls_after {
        socket.write_all(&bytes[..sent])?;
        // Until the other side hangs up.
        return socket.read_to_end(&mut Vec::new()).map(drop);
    }
    socket.write_all(&bytes[..sent])
}

fn path() -> DavPath {
    DavPath::parse("A%20B/01.FLAC").unwrap()
}

/// The head and the body the player gets.
fn get(url: &str, headers: &str) -> (String, Vec<u8>) {
    ask("GET", url, headers)
}

fn ask(method: &str, url: &str, headers: &str) -> (String, Vec<u8>) {
    let (address, target) = url
        .strip_prefix("http://")
        .unwrap()
        .split_once('/')
        .unwrap();
    let mut player = TcpStream::connect(address).unwrap();
    write!(
        player,
        "{method} /{target} HTTP/1.1\r\nHost: x\r\n{headers}\r\n"
    )
    .unwrap();
    let mut all = Vec::new();
    let _ = player.read_to_end(&mut all);
    let end = all.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let body = all.split_off(end + 4);
    (String::from_utf8(all).unwrap(), body)
}

#[test]
fn a_song_plays_without_the_player_knowing_the_server() {
    let server = Server::new(Habits::default());
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    assert!(url.starts_with("http://127.0.0.1:") && url.ends_with("/song.flac"));
    for secret in ["alice", "s3cret", "A%20B", &server.port.to_string()] {
        assert!(!url.contains(secret), "{secret}");
    }
    let (head, body) = get(&url, "");
    assert!(head.starts_with("HTTP/1.1 200 OK\r\n"), "{head}");
    assert!(head.contains("Accept-Ranges: bytes\r\n"));
    assert!(body == server.songs);
    // What opened it is what played: the server was asked once.
    assert_eq!(server.asked(), [Some("bytes=0-".into())]);
}

/// Songs that are passed on, and songs that are kept in a folder of `name`.
fn hints(name: &str) -> [Hint; 2] {
    let name = format!("linthra-stream-{}-{name}", std::process::id());
    let kept = Hint {
        duration: Some(Duration::from_secs(60)),
        folder: Some(std::env::temp_dir().join(name)),
    };
    [Hint::default(), kept]
}

#[test]
fn any_part_can_be_had_from_any_server() {
    let hints = hints("parts");
    for hint in &hints {
        any_part_can_be_had(hint);
    }
    let _ = std::fs::remove_dir(hints[1].folder.as_ref().unwrap());
}

fn any_part_can_be_had(hint: &Hint) {
    for habits in [
        Habits::default(),
        Habits {
            whole: true,
            ..Habits::default()
        },
        Habits {
            wrong_part: true,
            ..Habits::default()
        },
    ] {
        let server = Server::new(habits);
        let streams = server.streams();
        let url = streams.open(&path(), hint).unwrap();
        let all = &server.songs;
        let size = all.len();
        for (range, from, end) in [
            ("bytes=0-".to_owned(), 0, size),
            ("bytes=0-99".to_owned(), 0, 100),
            ("bytes=700001-".to_owned(), 700_001, size),
            ("bytes=5-5".to_owned(), 5, 6),
            ("bytes=-128".to_owned(), size - 128, size),
            (format!("bytes=100-{}", size * 2), 100, size),
        ] {
            let (head, body) = get(&url, &format!("Range: {range}\r\n"));
            assert!(head.starts_with("HTTP/1.1 206 "), "{range} {head}");
            let said = format!("Content-Range: bytes {from}-{}/{size}\r\n", end - 1);
            assert!(head.contains(&said), "{range} {head}");
            assert!(body == all[from..end], "{range}");
        }
        let (head, body) = get(&url, &format!("Range: bytes={size}-\r\n"));
        assert!(head.starts_with("HTTP/1.1 416 "), "{head}");
        assert!(head.contains(&format!("Content-Range: bytes */{size}\r\n")));
        assert!(body.is_empty());
        let (head, _) = get(&url, "Range: bytes=-0\r\n");
        assert!(head.starts_with("HTTP/1.1 416 "), "{head}");
        let (_, body) = get(&url, "Range: bytes=9-5\r\n");
        assert!(body == *all);
    }
}

#[test]
fn a_transfer_that_breaks_goes_on_where_it_stopped() {
    for whole in [false, true] {
        let server = Server::new(Habits {
            whole,
            cuts_after: Some(if whole { 1_100_000 } else { 500_000 }),
            ..Habits::default()
        });
        let streams = server.streams();
        let url = streams.open(&path(), &Hint::default()).unwrap();
        let (_, body) = get(&url, "");
        if whole {
            // This one can never give the end of it, and what came is right.
            assert!(body == server.songs[..1_100_000]);
        } else {
            assert!(body == server.songs);
            assert_eq!(server.asked().len(), 3);
        }
    }
}

#[test]
fn half_of_another_file_is_never_added() {
    for changes in [true, false] {
        let server = Server::new(Habits {
            cuts_after: Some(500_000),
            changes,
            grows: !changes,
            ..Habits::default()
        });
        let streams = server.streams();
        let url = streams.open(&path(), &Hint::default()).unwrap();
        let (head, body) = get(&url, "");
        assert!(head.contains(&format!("Content-Length: {}\r\n", server.songs.len())));
        assert!(body == server.songs[..500_000]);
    }
}

#[test]
fn a_whole_file_that_ends_before_the_part_is_no_song() {
    let server = Server::new(Habits {
        whole: true,
        cuts_after: Some(1000),
        ..Habits::default()
    });
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let (head, body) = get(&url, "Range: bytes=700001-\r\n");
    assert!(head.starts_with("HTTP/1.1 502 "), "{head}");
    assert!(body.is_empty());
}

#[test]
fn a_player_that_left_is_not_fetched_for() {
    let server = Server::new(Habits {
        cuts_after: Some(500_000),
        ..Habits::default()
    });
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let (address, target) = url
        .strip_prefix("http://")
        .unwrap()
        .split_once('/')
        .unwrap();
    let mut player = TcpStream::connect(address).unwrap();
    write!(player, "GET /{target} HTTP/1.1\r\n\r\n").unwrap();
    player.read_exact(&mut vec![0; 500_000]).unwrap();
    drop(player);
    std::thread::sleep(Duration::from_millis(600));
    assert_eq!(server.asked().len(), 1);
}

#[test]
fn a_file_of_unknown_length_plays_to_its_end() {
    let server = Server::new(Habits {
        whole: true,
        no_length: true,
        ..Habits::default()
    });
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let (head, body) = get(&url, "Range: bytes=0-\r\n");
    assert!(head.starts_with("HTTP/1.1 200 OK\r\n"), "{head}");
    assert!(!head.contains("Length") && !head.contains("Accept-Ranges"));
    assert!(body == server.songs);
    // A part of it can't be named, so all of it comes.
    for range in ["bytes=4000-", "bytes=-4000"] {
        let (head, body) = get(&url, &format!("Range: {range}\r\n"));
        assert!(head.starts_with("HTTP/1.1 200 OK\r\n"), "{head}");
        assert!(body == server.songs, "{range}");
    }
}

#[test]
fn what_is_wrong_is_known_before_the_player_starts() {
    for (status, problem) in [
        ("404 Not Found", Problem::Missing),
        ("403 Forbidden", Problem::Forbidden),
        ("401 Unauthorized", Problem::LoginRefused),
        ("503 Service Unavailable", Problem::ServerError(503)),
        ("416 Range Not Satisfiable", Problem::BadAnswer),
    ] {
        let server = Server::new(Habits {
            status: Some(status),
            ..Habits::default()
        });
        assert_eq!(
            server.streams().open(&path(), &Hint::default()),
            Err(problem),
            "{status}"
        );
    }
    for (page, header, problem) in [
        (true, "", Problem::NotWebdav),
        // Whatever it starts with.
        (
            false,
            "Content-Type: text/HTML; charset=utf-8\r\n",
            Problem::NotWebdav,
        ),
        // Nobody asked for that, and a player would hear noise.
        (false, "Content-Encoding: br\r\n", Problem::BadAnswer),
    ] {
        let server = Server::new(Habits {
            page,
            header,
            ..Habits::default()
        });
        assert_eq!(
            server.streams().open(&path(), &Hint::default()),
            Err(problem),
            "{header}"
        );
    }
}

#[test]
fn only_who_was_given_an_address_gets_a_song() {
    let server = Server::new(Habits::default());
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let base = url.split('/').take(3).collect::<Vec<_>>().join("/");
    for guess in [
        "/",
        "/song.flac",
        "//song.flac",
        "/00/song.flac",
        "/dav/A%20B/01.FLAC",
    ] {
        let (head, _) = get(&format!("{base}{guess}"), "");
        assert!(head.starts_with("HTTP/1.1 404 "), "{guess}");
    }
    let (head, _) = ask("PUT", &url, "");
    assert!(head.starts_with("HTTP/1.1 405 "), "{head}");
    let (head, body) = ask("HEAD", &url, "");
    assert!(head.contains(&format!("Content-Length: {}\r\n", server.songs.len())));
    assert!(body.is_empty());
}

#[test]
fn a_song_keeps_its_address_and_old_ones_go() {
    let server = Server::new(Habits::default());
    let streams = server.streams();
    let first = streams.open(&path(), &Hint::default()).unwrap();
    assert_eq!(streams.open(&path(), &Hint::default()).unwrap(), first);
    assert_eq!(lock(&streams.songs).len(), 1);
    for n in 0..MAX_SONGS {
        lock(&streams.songs).push_back(Arc::new(Song {
            id: 1000 + n as u64,
            path: DavPath::parse(&n.to_string()).unwrap(),
            token: n.to_string(),
            ready: Mutex::default(),
        }));
    }
    streams.open(&path(), &Hint::default()).unwrap();
    assert_eq!(lock(&streams.songs).len(), MAX_SONGS);
}

#[test]
fn signing_out_ends_what_plays() {
    let server = Server::new(Habits {
        stalls_after: Some(1000),
        ..Habits::default()
    });
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let (address, target) = url
        .strip_prefix("http://")
        .unwrap()
        .split_once('/')
        .unwrap();
    let mut player = TcpStream::connect(address).unwrap();
    write!(player, "GET /{target} HTTP/1.1\r\n\r\n").unwrap();
    player.read_exact(&mut [0; 100]).unwrap();
    let began = Instant::now();
    streams.close();
    let mut rest = Vec::new();
    let _ = player.read_to_end(&mut rest);
    assert!(began.elapsed() < Duration::from_secs(5));
    assert!(TcpStream::connect(address).is_err());
}

#[test]
fn whoever_keeps_a_song_can_tell_which_version_it_is() {
    let server = Server::new(Habits {
        header: "Last-Modified: Sun, 06 Nov 1994 08:49:37 GMT\r\n",
        ..Habits::default()
    });
    let streams = server.streams();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    for range in ["", "Range: bytes=9-\r\n"] {
        let (head, _) = get(&url, range);
        assert!(head.contains("ETag: \"0\"\r\n"), "{head}");
        let modified = "Last-Modified: Sun, 06 Nov 1994 08:49:37 GMT\r\n";
        assert!(head.contains(modified), "{head}");
    }
}

#[test]
fn a_song_that_the_server_calls_text_is_still_a_song() {
    for (called, told) in [
        ("text/plain", None),
        ("Text/Plain; charset=utf-8", None),
        ("application/json", Some("application/json")),
        ("audio/flac", Some("audio/flac")),
    ] {
        let server = Server::new(Habits {
            header: format!("Content-Type: {called}\r\n").leak(),
            ..Habits::default()
        });
        let streams = server.streams();
        let (head, body) = get(&streams.open(&path(), &Hint::default()).unwrap(), "");
        assert_eq!(body, server.songs);
        let kind = head
            .lines()
            .find_map(|line| line.strip_prefix("Content-Type: "));
        assert_eq!(kind, told, "{called}");
    }
}

#[test]
fn songs_being_kept_never_end_the_one_that_plays() {
    let server = Server::new(Habits::default());
    let held = super::super::running::Server::new(server.account());
    let plays = held
        .open_song(&path(), false, &Hint::default())
        .unwrap()
        .unwrap();
    let kept = held
        .open_song(&path(), true, &Hint::default())
        .unwrap()
        .unwrap();
    let address = |url: &str| url.split('/').nth(2).unwrap().to_owned();
    assert_ne!(address(&plays), address(&kept));
    assert!(get(&kept, "").1 == server.songs);
    held.close();
    for url in [plays, kept] {
        assert!(TcpStream::connect(address(&url)).is_err());
    }
}

#[test]
fn a_server_gives_no_song_once_it_was_left() {
    let server = Server::new(Habits::default());
    let held = super::super::running::Server::new(server.account());
    let url = held
        .open_song(&path(), false, &Hint::default())
        .unwrap()
        .unwrap();
    assert_eq!(
        held.open_song(&path(), false, &Hint::default())
            .unwrap()
            .unwrap(),
        url
    );
    held.close();
    assert_eq!(held.open_song(&path(), false, &Hint::default()), Ok(None));
    let address = url.split('/').nth(2).unwrap();
    assert!(TcpStream::connect(address).is_err());
}

/// An address on a Chromecast's side of the relay, for the song at `url`.
fn cast(relay: &Relay, url: &str) -> String {
    let (url, kind) = (url.to_owned(), "audio/flac".to_owned());
    relay.publish(1, Kind::Audio, url, kind).unwrap()
}

#[test]
fn a_chromecast_gets_the_song_and_nothing_about_the_server() {
    let server = Server::new(Habits {
        header: "Server: nas\r\nSet-Cookie: sid=1\r\nContent-Type: audio/x-flac\r\n",
        ..Habits::default()
    });
    let streams = server.streams();
    let here = Ipv4Addr::LOCALHOST;
    let relay = Relay::start(here, here).unwrap();
    let opened = streams.open(&path(), &Hint::default()).unwrap();
    let url = cast(&relay, &opened);
    let (head, body) = get(&url, "");
    assert!(head.starts_with("HTTP/1.1 200 OK\r\n"), "{head}");
    assert!(body == server.songs);
    let token = opened.split('/').nth(3).unwrap();
    let told = format!("{url} {head}").to_ascii_lowercase();
    for secret in ["alice", "s3cret", "nas", "sid", "etag", "%20", token] {
        assert!(!told.contains(secret), "{secret}: {told}");
    }
    assert!(!told.contains(&format!(":{}", server.port)), "{told}");

    let (head, body) = get(&url, "Range: bytes=700000-\r\n");
    assert!(
        head.starts_with("HTTP/1.1 206 Partial Content\r\n"),
        "{head}"
    );
    assert!(body == server.songs[700_000..]);
}

#[test]
fn a_chromecast_can_seek_and_go_on_whatever_the_server_does() {
    for habits in [
        Habits {
            whole: true,
            ..Habits::default()
        },
        Habits {
            cuts_after: Some(400_000),
            ..Habits::default()
        },
    ] {
        let server = Server::new(habits);
        let streams = server.streams();
        let here = Ipv4Addr::LOCALHOST;
        let relay = Relay::start(here, here).unwrap();
        let url = cast(&relay, &streams.open(&path(), &Hint::default()).unwrap());
        assert!(get(&url, "").1 == server.songs);
        let (head, body) = get(&url, "Range: bytes=500000-\r\n");
        assert!(
            head.starts_with("HTTP/1.1 206 Partial Content\r\n"),
            "{head}"
        );
        assert!(body == server.songs[500_000..]);
    }
}

#[test]
fn signing_out_ends_what_a_chromecast_plays() {
    let server = Server::new(Habits::default());
    let streams = server.streams();
    let here = Ipv4Addr::LOCALHOST;
    let relay = Relay::start(here, here).unwrap();
    let url = cast(&relay, &streams.open(&path(), &Hint::default()).unwrap());
    streams.close();
    let (head, body) = get(&url, "");
    assert!(head.starts_with("HTTP/1.1 502"), "{head}");
    assert!(body.is_empty());
}

#[test]
fn a_song_being_saved_leaves_the_connection_to_the_one_that_plays() {
    let server = Server::new(Habits::default());
    let client = Client::new(server.account()).unwrap();
    let is_behind = Arc::new(AtomicBool::new(true));
    let streams = Streams::start(Arc::new(client), Arc::clone(&is_behind)).unwrap();
    let url = streams.open(&path(), &Hint::default()).unwrap();
    let (address, target) = url[7..].split_once('/').unwrap();
    let mut saved = TcpStream::connect(address).unwrap();
    write!(saved, "GET /{target} HTTP/1.1\r\nHost: x\r\n\r\n").unwrap();
    std::thread::sleep(MAKE_ROOM * 5 / 2);
    // It got a little, for the downloader to stay.
    let mut buffer = vec![0; CHUNK];
    let mut came = 0;
    saved.set_nonblocking(true).unwrap();
    while let Ok(read) = saved.read(&mut buffer) {
        came += read;
    }
    assert!((TRICKLE..TRICKLE * 2).contains(&came), "{came}");
    // It goes on as soon as it can.
    let since = Instant::now();
    is_behind.store(false, Ordering::Relaxed);
    saved.set_nonblocking(false).unwrap();
    came += saved.read_to_end(&mut Vec::new()).unwrap();
    assert!(came > server.songs.len());
    assert!(since.elapsed() < MAKE_ROOM / 4);
}
