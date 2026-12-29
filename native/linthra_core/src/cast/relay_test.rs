//! The relay on its own, against servers and receivers that misbehave.

use std::io::{BufRead, BufReader};
use std::net::TcpListener;
use std::sync::atomic::Ordering;
use std::sync::{mpsc, Weak};
use std::time::Instant;

use super::*;

const HERE: Ipv4Addr = Ipv4Addr::LOCALHOST;
const SOON: Duration = Duration::from_secs(5);
const LOGIN: &str = "u=alice&t=5ebe2294";

/// A music server that answers every request with what `answer` makes of its
/// head. The connection then stays open until the relay closes it, which is
/// reported.
struct Server {
    port: u16,
    asked: mpsc::Receiver<String>,
    released: mpsc::Receiver<()>,
}

impl Server {
    fn new(answer: impl Fn(&str) -> Vec<u8> + Send + Sync + 'static) -> Self {
        let listener = TcpListener::bind((HERE, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let (tell_asked, asked) = mpsc::channel();
        let (tell_released, released) = mpsc::channel();
        let answer = Arc::new(answer);
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let mut stream = stream.unwrap();
                let (answer, asked) = (Arc::clone(&answer), tell_asked.clone());
                let released = tell_released.clone();
                std::thread::spawn(move || {
                    let mut lines = BufReader::new(stream.try_clone().unwrap());
                    let mut head = String::new();
                    loop {
                        head.clear();
                        while !head.ends_with("\r\n\r\n") {
                            if lines.read_line(&mut head).unwrap_or(0) == 0 {
                                let _ = released.send(());
                                return;
                            }
                        }
                        let _ = asked.send(head.clone());
                        if stream.write_all(&answer(&head)).is_err() {
                            let _ = released.send(());
                            return;
                        }
                    }
                });
            }
        });
        Server {
            port,
            asked,
            released,
        }
    }

    /// One that answers every request with this.
    fn saying(answer: impl Into<Vec<u8>>) -> Self {
        let answer = answer.into();
        Self::new(move |_| answer.clone())
    }

    fn url(&self, path: &str) -> String {
        format!("http://{HERE}:{}{path}?{LOGIN}", self.port)
    }
}

/// A whole answer with these headers.
fn answer(status: &str, headers: &str, body: &[u8]) -> Vec<u8> {
    let length = body.len();
    let head = format!("HTTP/1.1 {status}\r\n{headers}Content-Length: {length}\r\n\r\n");
    [head.as_bytes(), body].concat()
}

/// The head of an answer with more to come than any buffer holds, and some of
/// it.
fn long(body: usize) -> Vec<u8> {
    let head = "HTTP/1.1 200 OK\r\nContent-Type: audio/flac\r\nContent-Length: 999999999\r\n\r\n";
    [head.as_bytes(), &vec![7; body]].concat()
}

fn relay() -> Relay {
    Relay::start(HERE, HERE).unwrap()
}

fn relay_with(request: Duration, send: Duration) -> Relay {
    Relay::start_with(HERE, HERE, Limits { request, send }).unwrap()
}

fn publish(relay: &Relay, item: u64, kind: Kind, url: String) -> String {
    relay.publish(item, kind, url, "audio/mpeg".into()).unwrap()
}

/// Connects to the relay and asks for `url`.
fn ask(url: &str, headers: &str) -> TcpStream {
    let (host, path) = url["http://".len()..].split_once('/').unwrap();
    let mut stream = TcpStream::connect(host).unwrap();
    stream.set_read_timeout(Some(SOON)).unwrap();
    write!(stream, "GET /{path} HTTP/1.1\r\n{headers}\r\n").unwrap();
    stream
}

/// The whole answer, head and body. A connection that is cut counts as its
/// end; one that stays open is a failure.
fn all(mut stream: TcpStream) -> Vec<u8> {
    let mut answer = Vec::new();
    if let Err(e) = stream.read_to_end(&mut answer) {
        let still_open = matches!(
            e.kind(),
            io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
        );
        assert!(!still_open, "left open");
    }
    answer
}

fn get(url: &str, headers: &str) -> (u16, String, Vec<u8>) {
    let answer = all(ask(url, headers));
    let end = answer.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let head = String::from_utf8(answer[..end].to_vec()).unwrap();
    let status = head.split(' ').nth(1).unwrap().parse().unwrap();
    (status, head, answer[end + 4..].to_vec())
}

/// The status of what the relay makes of `answer`.
fn made_of(kind: Kind, headers: &str, answer: Vec<u8>) -> u16 {
    let server = Server::saying(answer);
    let relay = relay();
    get(&publish(&relay, 1, kind, server.url("/x")), headers).0
}

fn wait_until(what: &str, done: impl Fn() -> bool) {
    let until = Instant::now() + SOON;
    while !done() {
        assert!(Instant::now() < until, "{what}");
        std::thread::sleep(Duration::from_millis(10));
    }
}

fn open_connections(relay: &Relay) -> usize {
    relay.server.open_connections()
}

#[test]
fn a_receiver_that_stops_reading_is_let_go() {
    let server = Server::saying(long(20_000_000));
    let relay = relay_with(SOON, Duration::from_millis(300));
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));

    let stuck = ask(&url, "");
    server.asked.recv_timeout(SOON).unwrap();
    assert_eq!(open_connections(&relay), 1);

    wait_until("the thread is still stuck", || {
        open_connections(&relay) == 0
    });
    server
        .released
        .recv_timeout(SOON)
        .expect("the server's end");
    drop(stuck);
}

#[test]
fn one_that_reads_slowly_is_not() {
    let server = Server::saying(answer(
        "200 OK",
        "Content-Type: audio/flac\r\n",
        &vec![7; 9_000_000],
    ));
    let relay = relay_with(SOON, Duration::from_millis(400));
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));

    // Longer than the limit in all, never that long without taking any.
    let mut stream = ask(&url, "");
    let mut buffer = vec![0; 1_500_000];
    for _ in 0..5 {
        stream.read_exact(&mut buffer).unwrap();
        std::thread::sleep(Duration::from_millis(150));
    }
    assert!(all(stream).len() > 1_000_000);
}

#[test]
fn a_request_has_to_arrive_in_time() {
    let relay = relay_with(Duration::from_millis(400), SOON);
    let mut stream = TcpStream::connect(relay.server.address()).unwrap();
    // A byte now and then keeps no place occupied.
    let began = Instant::now();
    while stream.write_all(b"G").is_ok() {
        assert!(began.elapsed() < SOON, "still listening");
        std::thread::sleep(Duration::from_millis(50));
    }
    wait_until("the thread is still there", || {
        open_connections(&relay) == 0
    });
}

#[test]
fn taking_an_item_back_ends_its_downloads_and_no_others() {
    let server = Server::saying(long(100_000));
    let relay = relay();
    let old = publish(&relay, 1, Kind::Audio, server.url("/old"));
    let new = publish(&relay, 2, Kind::Audio, server.url("/new"));
    let (old, mut new) = (ask(&old, ""), ask(&new, ""));
    for _ in 0..2 {
        server.asked.recv_timeout(SOON).unwrap();
    }
    new.read_exact(&mut [0; 50_000]).unwrap();

    relay.keep_only(2);
    all(old);
    server.released.recv_timeout(SOON).expect("the old one");
    new.read_exact(&mut [0; 40_000]).unwrap();
    assert!(server.released.try_recv().is_err());

    relay.withdraw(2);
    all(new);
    server.released.recv_timeout(SOON).expect("the new one");
}

#[test]
fn taking_it_back_also_ends_a_wait_for_the_receiver() {
    let server = Server::saying(long(20_000_000));
    let relay = relay();
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));
    let stuck = ask(&url, "");
    server.asked.recv_timeout(SOON).unwrap();
    // Time for the buffers on the way to fill up.
    std::thread::sleep(Duration::from_millis(300));

    relay.withdraw(1);
    wait_until("the thread is still stuck", || {
        open_connections(&relay) == 0
    });
    drop(stuck);
}

#[test]
fn taking_it_back_also_ends_a_wait_for_the_server() {
    // It takes the request and says nothing.
    let server = Server::saying("");
    let relay = relay();
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));
    let waiting = ask(&url, "");
    server.asked.recv_timeout(SOON).unwrap();

    relay.withdraw(1);
    all(waiting);
    server
        .released
        .recv_timeout(SOON)
        .expect("the server's end");
    wait_until("the thread is still waiting", || {
        open_connections(&relay) == 0
    });
}

#[test]
fn closing_leaves_nothing_behind() {
    let server = Server::new(|head| match head.contains("/silent") {
        true => Vec::new(),
        false => long(20_000_000),
    });
    let relay = relay();
    let song = publish(&relay, 1, Kind::Audio, server.url("/song"));
    let silent = publish(&relay, 1, Kind::Audio, server.url("/silent"));
    // Full buffers, no answer yet, and nothing asked yet.
    let open = [
        ask(&song, ""),
        ask(&silent, ""),
        TcpStream::connect(relay.server.address()).unwrap(),
    ];
    for _ in 0..2 {
        server.asked.recv_timeout(SOON).unwrap();
    }
    wait_until("all three", || open_connections(&relay) == 3);
    let address = relay.server.address();
    // Every thread holds one of these.
    let shared: Weak<Shared> = Arc::downgrade(&relay.shared);

    let began = Instant::now();
    drop(relay);
    wait_until("a thread is left", || shared.strong_count() == 0);
    assert!(began.elapsed() < Duration::from_secs(3));
    for _ in 0..2 {
        server.released.recv_timeout(SOON).expect("a server's end");
    }
    open.into_iter().for_each(|stream| drop(all(stream)));
    assert!(TcpStream::connect(address).is_err());
}

#[test]
fn only_the_receiver_is_served() {
    let server = Server::saying(long(10));
    let relay = Relay::start(HERE, Ipv4Addr::new(127, 0, 0, 2)).unwrap();
    // Even with the right address, from someone else than the receiver.
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));
    let (host, path) = url["http://".len()..].split_once('/').unwrap();
    let mut stranger = TcpStream::connect(host).unwrap();
    stranger.set_read_timeout(Some(SOON)).unwrap();
    let _ = write!(stranger, "GET /{path} HTTP/1.1\r\n\r\n");
    assert!(all(stranger).is_empty());
    assert!(server.asked.try_recv().is_err());
}

#[test]
fn only_music_and_pictures_are_passed_on() {
    let typed = |kind: &str, body: &[u8]| {
        let header = format!("Content-Type: {kind}\r\n");
        answer("200 OK", &header, body)
    };
    for fine in [
        typed("audio/flac", b"fLaC"),
        typed("Audio/MPEG; x=y", b"ID3"),
        typed("video/mp4", b"\0\0\0\x20ftyp"),
        typed("application/ogg", b"OggS"),
        typed("application/octet-stream", b"\xff\xfb"),
        answer("200 OK", "", b"\xff\xfb"),
        typed("audio/flac", b""),
    ] {
        assert_eq!(made_of(Kind::Audio, "", fine), 200);
    }
    for bad in [
        typed("text/html", b"music"),
        typed("application/pdf", b"%PDF"),
        typed("application/problem+json", b"music"),
        typed("audio/x-mpegurl", b"music"),
        typed("audio/x-scpls", b"music"),
        typed("image/png", b"PNG"),
        typed("nonsense", b"music"),
        // A document whatever its type says, or when it says nothing.
        typed("audio/mpeg", b"{\"subsonic-response\":{}}"),
        typed("audio/mpeg", b"\xef\xbb\xbf \r\n<!doctype html>"),
        typed(
            "application/octet-stream",
            b"#EXTM3U\nhttp://music.example/",
        ),
        answer("200 OK", "", b"<html>"),
        typed("audio/flac\r\nContent-Encoding: gzip", b"\x1f\x8b"),
        // Not what was asked for.
        answer("404 Not Found", "Content-Type: audio/flac\r\n", b"x"),
        answer("204 No Content", "Content-Type: audio/flac\r\n", b""),
        answer(
            "206 Partial Content",
            "Content-Range: bytes 0-0/9\r\n",
            b"x",
        ),
    ] {
        let said = String::from_utf8_lossy(&bad).into_owned();
        assert_eq!(made_of(Kind::Audio, "", bad), 502, "{said}");
    }
    assert_eq!(made_of(Kind::Cover, "", typed("image/webp", b"RIFF")), 200);
    for bad in [
        typed("image/svg+xml", b"<svg/>"),
        typed("image/png", b"<svg/>"),
        typed("audio/flac", b"fLaC"),
        typed("text/plain", b"PNG"),
    ] {
        assert_eq!(made_of(Kind::Cover, "", bad), 502);
    }
}

#[test]
fn a_part_has_to_be_the_one_asked_for() {
    let part = |range: &str, body: &[u8]| {
        let headers = format!("Content-Type: audio/flac\r\nContent-Range: {range}\r\n");
        answer("206 Partial Content", &headers, body)
    };
    let asked = |range: &str, answer: Vec<u8>| {
        let beginning = part("bytes 0-3/99", b"song");
        let server = Server::new(move |head| match head.contains("bytes=0-65535") {
            true => beginning.clone(),
            false => answer.clone(),
        });
        let relay = relay();
        let url = publish(&relay, 1, Kind::Audio, server.url("/x"));
        get(&url, &format!("Range: {range}\r\n")).0
    };
    assert_eq!(asked("bytes=5-8", part("bytes 5-8/99", b"song")), 206);
    assert_eq!(asked("bytes=5-", part("bytes 5-8/9", b"song")), 206);
    assert_eq!(asked("bytes=5-", part("bytes 5-8/*", b"song")), 206);
    assert_eq!(asked("bytes=-4", part("bytes 5-8/9", b"song")), 206);
    // From the middle it can look like anything.
    assert_eq!(asked("bytes=5-", part("bytes 5-8/9", b"<{[<")), 206);
    assert_eq!(asked("bytes=0-", part("bytes 0-3/9", b"<{[<")), 502);
    for wrong in [
        "bytes 0-3/9",
        "bytes 5-9/99",
        "bytes 8-5/9",
        "bytes 5-8/8",
        "bytes 5-18446744073709551615/*",
        "bytes */9",
        "alice",
    ] {
        assert_eq!(asked("bytes=5-", part(wrong, b"song")), 502, "{wrong}");
    }
}

#[test]
fn what_a_server_says_about_itself_stays_here() {
    let server = Server::new(|head| {
        let telling = "Server: Navidrome\r\nSet-Cookie: id=secret\r\nETag: \"alice-secret\"\r\n\
             Last-Modified: secret\r\nX-Url: http://secret.example/alice\r\n\
             Accept-Ranges: secret\r\nContent-Disposition: attachment; filename=secret\r\n";
        if head.contains("/past") {
            let range = "Content-Range: secret\r\n";
            let headers = format!("{telling}{range}");
            answer("416 Range Not Satisfiable", &headers, b"secret for alice")
        } else if head.contains("/song") {
            let headers = format!("Content-Type: audio/flac; name=secret\r\n{telling}");
            answer("200 OK", &headers, b"song")
        } else {
            answer("500 secret", telling, b"secret for alice")
        }
    });
    let relay = relay();
    for (path, status, body) in [("/song", 200, "song"), ("/past", 416, ""), ("/x", 502, "")] {
        let url = publish(&relay, 1, Kind::Audio, server.url(path));
        let (said, head, got) = get(&url, "Range: bytes=9-\r\n");
        assert_eq!((said, got.as_slice()), (status, body.as_bytes()));
        for private in ["secret", "alice", "Navidrome", "Server", "ETag"] {
            assert!(!head.contains(private), "{head}");
        }
    }
}

#[test]
fn a_redirect_stays_on_the_same_server() {
    let to = |url: &str, location: &str| redirected(url, location);
    let from = "http://music.example:4533/rest/stream?u=alice";
    for (location, leads) in [
        ("/other?x=1", "http://music.example:4533/other?x=1"),
        ("other", "http://music.example:4533/rest/other"),
        ("//music.example:4533/y", "http://music.example:4533/y"),
        ("http://MUSIC.example:4533/y", "http://MUSIC.example:4533/y"),
        // Its TLS side is often on another port.
        ("https://music.example/y", "https://music.example/y"),
        (
            "https://music.example:8920/y",
            "https://music.example:8920/y",
        ),
    ] {
        assert_eq!(to(from, location).as_deref(), Some(leads));
    }
    for elsewhere in [
        "http://other.example:4533/y",
        "https://other.example/y",
        // Another program on the same machine.
        "http://music.example/y",
        "http://music.example:8080/y",
        "//music.example/y",
        "ftp://music.example:4533/y",
        "file:///etc/passwd",
        "http://music.example:4533@other.example/y",
        "http://",
    ] {
        assert_eq!(to(from, elsewhere), None, "{elsewhere}");
    }
    // The usual port, said or not, is the same port.
    assert!(to("http://music.example/x", "http://music.example:80/y").is_some());
    assert!(to("https://music.example:443/x", "https://music.example/y").is_some());
    // Never out of TLS, never to another port of it.
    assert_eq!(
        to("https://music.example/x", "http://music.example/y"),
        None
    );
    assert_eq!(
        to("https://music.example/x", "http://music.example:443/y"),
        None
    );
    assert_eq!(
        to("https://music.example/x", "https://music.example:8443/y"),
        None
    );
}

#[test]
fn a_redirect_to_another_port_is_not_followed() {
    let other = Server::saying(answer("200 OK", "Content-Type: audio/flac\r\n", b"x"));
    let location = format!("Location: {}\r\n", other.url("/x"));
    let server = Server::saying(answer("302 Found", &location, b""));
    let relay = relay();
    let url = publish(&relay, 1, Kind::Audio, server.url("/song"));
    assert_eq!(get(&url, "").0, 502);
    assert!(other.asked.try_recv().is_err());

    // Nor is one that goes round in circles.
    let circle = Server::saying(answer("302 Found", "Location: /again\r\n", b""));
    let url = publish(&relay, 1, Kind::Audio, circle.url("/song"));
    assert_eq!(get(&url, "").0, 502);
    assert_eq!(circle.asked.try_iter().count(), MAX_REDIRECTS + 1);
}

/// A song that says whose it is at both ends.
fn signed_song() -> Vec<u8> {
    let owner = vec![b'@'; 300];
    let mut song = b"ID3\x04\0\0\0\0\x02\x2c".to_vec();
    song.extend(&owner);
    song.extend(std::iter::repeat_n(7, 200_000));
    song.extend(b"TAG");
    song.extend(&owner[..125]);
    song
}

/// Serves any part of `song`.
fn in_parts(song: Vec<u8>) -> impl Fn(&str) -> Vec<u8> {
    move |head| {
        let head = head.to_ascii_lowercase();
        let Some((_, range)) = head.split_once("range: bytes=") else {
            let headers = "Content-Type: audio/mpeg\r\nAccept-Ranges: bytes\r\n";
            return answer("200 OK", headers, &song);
        };
        let (from, to) = range.split_once("\r\n").unwrap().0.split_once('-').unwrap();
        let from: usize = from.parse().unwrap();
        let to = to.parse().unwrap_or(song.len() - 1);
        let size = song.len();
        let headers =
            format!("Content-Type: audio/mpeg\r\nContent-Range: bytes {from}-{to}/{size}\r\n");
        answer("206 Partial Content", &headers, &song[from..=to])
    }
}

#[test]
fn what_a_song_says_about_its_owner_stays_here() {
    let song = signed_song();
    for headers in ["", "Range: bytes=0-\r\n"] {
        let server = Server::new(in_parts(song.clone()));
        let relay = relay();
        let url = publish(&relay, 1, Kind::Audio, server.url("/x"));
        let (_, _, body) = get(&url, headers);
        assert_eq!(body.len(), song.len());
        assert!(!body.contains(&b'@'));
        assert_eq!(body[310..200_310], song[310..200_310]);
        // The song itself, and its end.
        assert_eq!(server.asked.try_iter().count(), 2);
        assert!(!get(&url, "").2.contains(&b'@'));
        assert_eq!(server.asked.try_iter().count(), 1);
    }
}

#[test]
fn a_part_of_a_song_does_not_tell_either() {
    let song = signed_song();
    let last = song.len() - 1;
    for part in ["0-1", "50-99", "200000-", &format!("{last}-{last}")] {
        let server = Server::new(in_parts(song.clone()));
        let relay = relay();
        let url = publish(&relay, 1, Kind::Audio, server.url("/x"));
        let (status, _, body) = get(&url, &format!("Range: bytes={part}\r\n"));
        assert_eq!(status, 206, "{part}");
        assert!(!body.contains(&b'@'), "{part}");
    }
}

#[test]
fn a_song_made_on_the_way_is_blanked_too() {
    // Converted by the server: no length, no ranges.
    let song = signed_song()[..200_310].to_vec();
    let head = "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nTransfer-Encoding: chunked\r\n\r\n";
    let size = format!("{:x}\r\n", song.len());
    let server =
        Server::saying([head.as_bytes(), size.as_bytes(), &song, b"\r\n0\r\n\r\n"].concat());
    let relay = relay();
    let url = publish(&relay, 1, Kind::Audio, server.url("/x"));
    let (status, _, body) = get(&url, "Range: bytes=0-\r\n");
    assert_eq!(status, 200);
    assert!(!body.contains(&b'@'));
    assert_eq!(server.asked.try_iter().count(), 1);
}

#[test]
fn a_song_that_can_not_be_looked_through_is_not_passed_on() {
    let serve = in_parts(signed_song());
    let down = std::sync::atomic::AtomicBool::new(true);
    let server = Server::new(move |head| {
        if !head.contains("bytes=0-") && down.swap(false, Ordering::SeqCst) {
            return answer("503 Service Unavailable", "", b"");
        }
        serve(head)
    });
    let relay = relay();
    let url = publish(&relay, 1, Kind::Audio, server.url("/x"));
    assert_eq!(get(&url, "Range: bytes=0-\r\n").0, 502);
    // And the next try finds out.
    let (status, _, body) = get(&url, "Range: bytes=0-\r\n");
    assert_eq!(status, 206);
    assert!(!body.contains(&b'@'));
}
