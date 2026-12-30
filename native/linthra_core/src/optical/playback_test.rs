use super::*;
use crate::optical::drive::Tray;
use std::collections::BTreeSet;
use std::io::Read;

/// A disc, and what is wrong with it.
#[derive(Clone, Default)]
struct Disc {
    starts: Vec<i32>,
    lead_out: i32,
    scratches: BTreeSet<i32>,
}

#[derive(Default)]
struct State {
    disc: Option<Disc>,
    /// Swapped in once this many batches were read.
    swap: Option<(usize, Option<Disc>)>,
    batches: usize,
    checks: usize,
    /// How many hold the drive now.
    open: usize,
}

#[derive(Clone, Default)]
struct FakeDrive(Arc<Mutex<State>>);

struct Held(FakeDrive);

impl Drop for Held {
    fn drop(&mut self) {
        lock(&self.0 .0).open -= 1;
    }
}

fn no_disc() -> io::Error {
    io::Error::from_raw_os_error(libc::ENOMEDIUM)
}

/// What is on every disc at `lba`: no two frames are alike.
fn frame(lba: i32) -> Vec<u8> {
    let mut frame = Vec::with_capacity(FRAME_BYTES);
    for at in 0..FRAME_BYTES as i32 / 4 {
        frame.extend_from_slice(&(lba * 1000 + at + 1).to_le_bytes());
    }
    frame
}

impl Held {
    fn disc(&self) -> io::Result<Disc> {
        lock(&self.0 .0).disc.clone().ok_or_else(no_disc)
    }
}

impl Drive for Held {
    fn tray(&self) -> io::Result<Tray> {
        lock(&self.0 .0).checks += 1;
        Ok(self.disc().map_or(Tray::Empty, |_| Tray::Disc))
    }
    fn track_range(&self) -> io::Result<(u8, u8)> {
        Ok((1, self.disc()?.starts.len() as u8))
    }
    fn track_start(&self, track: u8) -> io::Result<(i32, u8)> {
        Ok((self.disc()?.starts[usize::from(track) - 1], 0))
    }
    fn lead_out(&self) -> io::Result<i32> {
        Ok(self.disc()?.lead_out)
    }
    fn cd_text(&self, _: usize) -> Option<Vec<u8>> {
        None
    }
    fn read_audio(&self, lba: i32, out: &mut [u8]) -> io::Result<()> {
        {
            let mut state = lock(&self.0 .0);
            state.batches += 1;
            let batches = state.batches;
            if let Some((_, disc)) = state.swap.take_if(|(at, _)| *at < batches) {
                state.disc = disc;
                // Nothing can be read while a disc is being swapped.
                return Err(io::Error::from_raw_os_error(libc::EIO));
            }
        }
        let disc = self.disc()?;
        for (at, out) in out.as_chunks_mut::<FRAME_BYTES>().0.iter_mut().enumerate() {
            let lba = lba + at as i32;
            if disc.scratches.contains(&lba) {
                return Err(io::Error::from_raw_os_error(libc::EIO));
            }
            assert!(lba < disc.lead_out, "read past the end of the disc");
            out.copy_from_slice(&frame(lba));
        }
        Ok(())
    }
}

impl FakeDrive {
    fn with(disc: &Disc) -> Self {
        let drive = FakeDrive::default();
        drive.insert(Some(disc.clone()));
        drive
    }

    fn insert(&self, disc: Option<Disc>) {
        lock(&self.0).disc = disc;
    }

    fn player(&self) -> Player {
        let drive = self.clone();
        Player::start(Arc::new(move |device: &str| {
            if device != "/dev/sr0" {
                return Err(Problem::DriveUnavailable);
            }
            lock(&drive.0).open += 1;
            Ok(Box::new(Held(drive.clone())) as Box<dyn Drive>)
        }))
        .unwrap()
    }
}

/// Three tracks of 10, 40 and 6 seconds.
fn disc() -> Disc {
    Disc {
        starts: vec![0, 750, 3750],
        lead_out: 4200,
        scratches: BTreeSet::new(),
    }
}

fn id(disc: &Disc) -> String {
    let drive = FakeDrive::with(disc);
    lock(&drive.0).open += 1;
    contents(&Held(drive)).unwrap().disc_id().unwrap()
}

struct Answer {
    head: String,
    body: Vec<u8>,
}

impl Answer {
    fn announced(&self) -> usize {
        let length = self.head.split("Content-Length: ").nth(1).unwrap();
        length.split("\r\n").next().unwrap().parse().unwrap()
    }
}

fn ask(url: &str, method: &str, range: Option<&str>) -> Answer {
    let (host, path) = url
        .strip_prefix("http://")
        .and_then(|rest| rest.split_once('/'))
        .unwrap();
    let mut socket = TcpStream::connect(host).unwrap();
    let range = range.map_or(String::new(), |range| format!("Range: {range}\r\n"));
    write!(
        socket,
        "{method} /{path} HTTP/1.1\r\nHost: {host}\r\n{range}\r\n"
    )
    .unwrap();
    let mut answer = Vec::new();
    socket.read_to_end(&mut answer).unwrap();
    let at = answer
        .windows(4)
        .position(|end| end == b"\r\n\r\n")
        .unwrap()
        + 4;
    Answer {
        head: String::from_utf8(answer[..at].to_vec()).unwrap(),
        body: answer.split_off(at),
    }
}

fn song(from: i32, to: i32) -> Vec<u8> {
    (from..to).flat_map(frame).collect()
}

#[test]
fn a_track_is_a_wav_of_exactly_what_is_on_the_disc() {
    let drive = FakeDrive::with(&disc());
    let player = drive.player();
    for (number, from, to) in [(1, 0, 750), (2, 750, 3750), (3, 3750, 4200)] {
        let url = player.open("/dev/sr0", &id(&disc()), number).unwrap();
        let answer = ask(&url, "GET", None);
        assert!(answer.head.starts_with("HTTP/1.1 200 OK\r\n"));
        assert!(answer.head.contains("Content-Type: audio/wav\r\n"));
        let sound = song(from, to);
        assert_eq!(answer.announced(), 44 + sound.len());
        let (header, body) = answer.body.split_at(44);
        assert_eq!(&header[..4], b"RIFF");
        let sizes = [&header[4..8], &header[40..]]
            .map(|size| u32::from_le_bytes(size.try_into().unwrap()) as usize);
        assert_eq!(sizes, [36 + sound.len(), sound.len()]);
        assert!(body == sound, "track {number}");
    }
    assert_eq!(lock(&drive.0).open, 0);
}

#[test]
fn any_part_of_it_can_be_sought() {
    let drive = FakeDrive::with(&disc());
    let player = drive.player();
    let url = player.open("/dev/sr0", &id(&disc()), 3).unwrap();
    let whole = ask(&url, "GET", None).body;
    let size = whole.len();
    for (from, to) in [
        (0, 0),
        (0, 43),
        (10, 60),
        (43, 44),
        (44, 45),
        (45, size - 1),
        (44 + 2352, 44 + 2352),
        (44 + 2352 - 1, 44 + 2352 * 3),
        (100_001, 700_007),
        (size - 1, size - 1),
    ] {
        let part = ask(&url, "GET", Some(&format!("bytes={from}-{to}")));
        assert!(part.head.starts_with("HTTP/1.1 206 "), "{}", part.head);
        let named = format!("Content-Range: bytes {from}-{to}/{size}\r\n");
        assert!(part.head.contains(&named), "{}", part.head);
        assert!(part.body == whole[from..=to], "{from}-{to}");
    }
    let last = ask(&url, "GET", Some("bytes=-5000"));
    assert!(last.body == whole[size - 5000..]);
    let past = ask(&url, "GET", Some(&format!("bytes={size}-")));
    assert!(past.head.starts_with("HTTP/1.1 416 "));
    let head = ask(&url, "HEAD", None);
    assert_eq!((head.announced(), head.body.len()), (size, 0));
}

/// Not a song that breaks off, which the player would ask for again and again.
#[test]
fn a_track_whose_disc_left_is_gone() {
    let drive = FakeDrive::with(&disc());
    let player = drive.player();
    let url = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
    drive.insert(None);
    for range in [None, Some("bytes=500000-")] {
        let answer = ask(&url, "GET", range);
        assert!(answer.head.starts_with("HTTP/1.1 410 "), "{}", answer.head);
    }
    drive.insert(Some(disc()));
    assert!(ask(&url, "GET", None).head.starts_with("HTTP/1.1 200 "));
}

#[test]
fn an_address_nobody_gave_leads_nowhere() {
    let player = FakeDrive::with(&disc()).player();
    let url = player.open("/dev/sr0", &id(&disc()), 1).unwrap();
    let other = url.replace("/track.wav", "x/track.wav");
    assert!(ask(&other, "GET", None).head.starts_with("HTTP/1.1 404 "));
    let post = ask(&url, "POST", None);
    assert!(post.head.starts_with("HTTP/1.1 405 "));
}

#[test]
fn a_track_opened_twice_keeps_its_address() {
    let player = FakeDrive::with(&disc()).player();
    let first = player.open("/dev/sr0", &id(&disc()), 1).unwrap();
    let other = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
    assert_ne!(first, other);
    assert_eq!(player.open("/dev/sr0", &id(&disc()), 1).unwrap(), first);
}

#[test]
fn only_a_track_of_the_disc_in_the_drive_is_opened() {
    let drive = FakeDrive::with(&disc());
    let player = drive.player();
    let open = |device, number| player.open(device, &id(&disc()), number);
    assert_eq!(open("/dev/sr0", 4), Err(NoTrack::Missing));
    let unplugged = NoTrack::Drive(Problem::DriveUnavailable);
    assert_eq!(open("/dev/sr1", 1), Err(unplugged));
    drive.insert(None);
    assert_eq!(open("/dev/sr0", 1), Err(NoTrack::Drive(Problem::NoDisc)));
    let mut other = disc();
    other.starts[1] += 1;
    drive.insert(Some(other));
    assert_eq!(open("/dev/sr0", 1), Err(NoTrack::OtherDisc));
    // Back in, it plays again.
    drive.insert(Some(disc()));
    assert!(open("/dev/sr0", 1).is_ok());
}

/// The song stops short of what was announced, which is how the player tells
/// that from its end. Not a sound of the other disc is heard.
#[test]
fn a_disc_that_leaves_ends_the_song_short() {
    let mut other = disc();
    other.starts[1] += 1;
    for next in [None, Some(other)] {
        let drive = FakeDrive::with(&disc());
        let player = drive.player();
        let url = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
        lock(&drive.0).swap = Some((20, next));
        let answer = ask(&url, "GET", None);
        assert!(answer.body.len() < answer.announced());
        let sound = &answer.body[44..];
        assert!(!sound.is_empty());
        assert!(sound == &song(750, 3750)[..sound.len()]);
        assert_eq!(lock(&drive.0).open, 0);
    }
}

/// The player's buffer is full or the music paused: nothing is read for a
/// while, so nothing fails while the disc is swapped.
#[test]
fn a_disc_swapped_during_a_pause_is_noticed() {
    let drive = FakeDrive::with(&disc());
    let player = drive.player();
    let url = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
    let track = lock(&player.tracks).back().unwrap().clone();
    drop(url);
    let mut reading = Reading::of(&track, &*player.drives);
    let mut sound = vec![0; FRAME_BYTES];
    let is_over = || false;
    reading.read(0, &mut sound, &is_over).unwrap();
    let checks = lock(&drive.0).checks;
    reading.read(1, &mut sound, &is_over).unwrap();
    // Sooner than a disc can be swapped, it isn't asked again.
    assert_eq!(lock(&drive.0).checks, checks);
    let mut other = disc();
    other.lead_out += 1;
    drive.insert(Some(other));
    reading.checked = reading.checked.map(|then| then - SAME_FOR);
    assert!(reading.read(2, &mut sound, &is_over).is_err());
}

/// One that is held can't be ejected from the desktop.
#[test]
fn a_drive_nobody_reads_from_is_let_go() {
    let mut long = disc();
    // A minute of silence more than any socket buffers.
    long.starts[2] = 30_000;
    long.lead_out = 31_000;
    let drive = FakeDrive::with(&long);
    let player = drive.player();
    let url = player.open("/dev/sr0", &id(&long), 2).unwrap();
    let host = url.trim_start_matches("http://").split('/').next().unwrap();
    let mut socket = TcpStream::connect(host).unwrap();
    let path = &url[7 + host.len()..];
    write!(socket, "GET {path} HTTP/1.1\r\n\r\n").unwrap();
    // It reads on until nothing more fits, then holds nothing.
    let mut before = usize::MAX;
    for _ in 0..200 {
        std::thread::sleep(Duration::from_millis(50));
        let batches = lock(&drive.0).batches;
        if batches == before && batches > 0 {
            break;
        }
        before = batches;
    }
    let state = lock(&drive.0);
    assert!(state.batches * BATCH < 29_000);
    assert_eq!(state.open, 0);
}

#[test]
fn a_scratch_is_a_gap_in_the_song() {
    let mut scratched = disc();
    scratched.scratches = [760, 761, 762, 1500, 3749].into();
    let player = FakeDrive::with(&scratched).player();
    let url = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
    let answer = ask(&url, "GET", None);
    assert_eq!(answer.body.len(), answer.announced());
    let mut expected = song(750, 3750);
    for lba in scratched.scratches {
        let at = (lba - 750) as usize * FRAME_BYTES;
        expected[at..at + FRAME_BYTES].fill(0);
    }
    assert!(answer.body[44..] == expected);
}

#[test]
fn a_disc_that_cant_be_read_any_more_ends_the_song() {
    let mut broken = disc();
    broken.scratches = (1000..3750).collect();
    let player = FakeDrive::with(&broken).player();
    let url = player.open("/dev/sr0", &id(&disc()), 2).unwrap();
    let answer = ask(&url, "GET", None);
    assert!(answer.body.len() < answer.announced());
    assert!(answer.body[44..].starts_with(&song(750, 950)));
}
