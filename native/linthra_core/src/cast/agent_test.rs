//! The whole agent against a made-up receiver and a made-up music server, on
//! real sockets.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, SocketAddrV4, TcpListener, TcpStream};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use rustls::pki_types::{CertificateDer, PrivateKeyDer};
use rustls::{ServerConfig, ServerConnection, StreamOwned};

use super::agent::{Agent, Over, Report, Track};
use super::device_auth;
use super::proto;
use super::session::{Command, End, Event, Playback};
use super::testing::*;
use super::wire::{Message, Payload, Unframer};
use crate::subsonic::json::{self, Value};

const LOGIN: &str = "u=alice&t=5ebe2294ecd0e0f08eab7690d2a6ee69&s=c19b2d";
const SOON: Duration = Duration::from_secs(10);

/// A music server with one song and one cover, for whoever has the login.
struct Music {
    port: u16,
    asked: Arc<Mutex<Vec<String>>>,
}

fn song() -> Vec<u8> {
    (0..300_000u32).map(|n| (n % 251) as u8).collect()
}

impl Music {
    fn new() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let asked = Arc::new(Mutex::new(Vec::new()));
        let log = Arc::clone(&asked);
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let log = Arc::clone(&log);
                std::thread::spawn(move || Self::answer(stream.unwrap(), &log));
            }
        });
        Music { port, asked }
    }

    fn answer(mut stream: TcpStream, log: &Mutex<Vec<String>>) {
        let mut head = String::new();
        let mut reader = BufReader::new(stream.try_clone().unwrap());
        while !head.ends_with("\r\n\r\n") {
            if reader.read_line(&mut head).unwrap_or(0) == 0 {
                return;
            }
        }
        log.lock().unwrap().push(head.clone());
        let target = head.split(' ').nth(1).unwrap().to_owned();
        let range = head.lines().find_map(|line| {
            line.to_ascii_lowercase()
                .strip_prefix("range: bytes=")
                .map(str::to_owned)
        });
        let song = song();
        let ok = |kind: &str, body: &[u8]| {
            let mut answer = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: {kind}\r\nContent-Length: {}\r\n\
                 Set-Cookie: session=secret\r\nServer: music\r\nConnection: close\r\n\r\n",
                body.len()
            )
            .into_bytes();
            answer.extend_from_slice(body);
            answer
        };
        let (path, query) = target.split_once('?').unwrap_or((&target, ""));
        let answer = if path == "/elsewhere" {
            b"HTTP/1.1 302 Found\r\nLocation: http://localhost:1/x\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec()
        } else if path == "/moved" {
            format!("HTTP/1.1 302 Found\r\nLocation: /song?{query}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes()
        } else if query != LOGIN {
            // As Subsonic says it.
            ok(
                "application/json",
                b"{\"error\":\"wrong password for alice\"}",
            )
        } else if path == "/cover" {
            ok("image/png", b"PNG")
        } else if path == "/endless" {
            let mut answer =
                b"HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nConnection: close\r\n\r\n"
                    .to_vec();
            answer.extend_from_slice(&song);
            answer
        } else if path == "/stuck" {
            let mut answer =
                b"HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: 999999\r\n\r\n"
                    .to_vec();
            answer.extend_from_slice(b"start");
            stream.write_all(&answer).unwrap();
            // Nothing more, until the relay hangs up.
            let _ = reader.read_line(&mut head);
            return;
        } else if let Some((from, to)) = range.as_deref().and_then(|r| r.split_once('-')) {
            let from: usize = from.parse().unwrap();
            if from >= song.len() {
                b"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */300000\r\nContent-Length: 11\r\nConnection: close\r\n\r\nfor alice!\n".to_vec()
            } else {
                let to = to.parse().unwrap_or(song.len() - 1);
                let mut answer = format!(
                    "HTTP/1.1 206 Partial Content\r\nContent-Type: audio/flac\r\n\
                     Content-Range: bytes {from}-{to}/{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                    song.len(),
                    to - from + 1
                )
                .into_bytes();
                answer.extend_from_slice(&song[from..=to]);
                answer
            }
        } else {
            ok("audio/flac", &song)
        };
        let _ = stream.write_all(&answer);
    }

    fn url(&self, path: &str) -> String {
        format!("http://127.0.0.1:{}{path}?{LOGIN}", self.port)
    }

    fn track(&self, id: u64) -> Track {
        Track {
            id,
            url: self.url("/song"),
            content_type: "audio/flac".into(),
            title: Some("Song".into()),
            artwork: Some(self.url("/cover")),
            ..Track::default()
        }
    }
}

/// A receiver: proves itself (or not), starts a player, takes every LOAD.
struct Speaker {
    address: SocketAddrV4,
    /// Every message it was sent, and its raw text.
    heard: Receiver<(Message, String)>,
    say: Sender<Message>,
}

impl Speaker {
    fn new(genuine: bool) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let SocketAddr::V4(address) = listener.local_addr().unwrap() else {
            unreachable!()
        };
        let (told, heard) = mpsc::channel();
        let (say, to_say) = mpsc::channel();
        std::thread::spawn(move || {
            let (socket, _) = listener.accept().unwrap();
            Self::serve(socket, genuine, &told, &to_say);
        });
        Speaker {
            address,
            heard,
            say,
        }
    }

    fn serve(
        socket: TcpStream,
        genuine: bool,
        told: &Sender<(Message, String)>,
        to_say: &Receiver<Message>,
    ) {
        let certificate = connection().signed(&CONNECTION_KEY, &CONNECTION_KEY);
        let key = PrivateKeyDer::try_from(CONNECTION_KEY.der.clone()).unwrap();
        let config = ServerConfig::builder_with_provider(crate::http::crypto())
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![CertificateDer::from(certificate.clone())], key)
            .unwrap();
        socket
            .set_read_timeout(Some(Duration::from_millis(20)))
            .unwrap();
        let mut tls = StreamOwned::new(ServerConnection::new(Arc::new(config)).unwrap(), socket);
        let mut unframer = Unframer::default();
        let mut buffer = [0; 4096];
        loop {
            while let Ok(message) = to_say.try_recv() {
                if tls.write_all(&message.frame()).is_err() {
                    return;
                }
            }
            match tls.read(&mut buffer) {
                Ok(0) => return,
                Ok(read) => unframer.push(&buffer[..read]),
                Err(e)
                    if matches!(
                        e.kind(),
                        std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                    ) =>
                {
                    continue
                }
                Err(_) => return,
            }
            while let Some(message) = unframer.next().unwrap() {
                if let Some(answer) = Self::answer(&message, genuine, &certificate) {
                    let _ = tls.write_all(&answer.frame());
                }
                let raw = format!("{message:?}");
                if told.send((message, raw)).is_err() {
                    return;
                }
            }
        }
    }

    fn answer(message: &Message, genuine: bool, certificate: &[u8]) -> Option<Message> {
        let reply = |payload| Message {
            source: message.destination.clone(),
            destination: message.source.clone(),
            namespace: message.namespace.clone(),
            payload,
        };
        let text = match &message.payload {
            Payload::Binary(question) => {
                assert_eq!(message.namespace, device_auth::NAMESPACE);
                let (_, challenge) = proto::fields(question).next().unwrap().unwrap();
                let (_, nonce) = proto::fields(challenge.bytes().unwrap())
                    .next()
                    .unwrap()
                    .unwrap();
                let nonce = nonce.bytes().unwrap().try_into().unwrap();
                let mut proof = Proof::new(&nonce, certificate);
                if !genuine {
                    proof.device = device().signed(&DEVICE, &DEVICE);
                }
                return Some(reply(Payload::Binary(proof.message())));
            }
            Payload::Text(text) => json::parse(text).unwrap(),
        };
        let request = match text.get("requestId") {
            Some(Value::Int(id)) => *id,
            _ => 0,
        };
        let answer = match text.get("type").and_then(Value::as_str)? {
            "LAUNCH" => format!(
                "{{\"requestId\":{request},\"type\":\"RECEIVER_STATUS\",\"status\":{{\
                 \"applications\":[{{\"appId\":\"CC1AD845\",\"transportId\":\"p\",\
                 \"sessionId\":\"s\"}}],\"volume\":{{\"level\":0.25}}}}}}"
            ),
            "LOAD" => format!(
                "{{\"requestId\":{request},\"type\":\"MEDIA_STATUS\",\"status\":[{{\
                 \"mediaSessionId\":{request},\"playerState\":\"PLAYING\",\"currentTime\":0}}]}}"
            ),
            "STOP" => {
                format!("{{\"requestId\":{request},\"type\":\"RECEIVER_STATUS\",\"status\":{{}}}}")
            }
            "PING" => "{\"type\":\"PONG\"}".into(),
            _ => return None,
        };
        Some(reply(Payload::Text(answer)))
    }

    /// The next message of this type.
    fn hears(&self, kind: &str) -> Value {
        let until = Instant::now() + SOON;
        loop {
            let (message, _) = self
                .heard
                .recv_timeout(until.saturating_duration_since(Instant::now()))
                .unwrap_or_else(|_| panic!("no {kind}"));
            if let Payload::Text(text) = &message.payload {
                let body = json::parse(text).unwrap();
                if body.get("type").and_then(Value::as_str) == Some(kind) {
                    return body;
                }
            }
        }
    }
}

struct Phone {
    agent: Agent,
    reports: Receiver<Report>,
}

impl Phone {
    fn call(speaker: &Speaker) -> Self {
        let (tell, reports) = mpsc::channel();
        let agent = Agent::open_here(static_roots(), speaker.address, None, move |report| {
            let _ = tell.send(report);
        })
        .unwrap();
        Phone { agent, reports }
    }

    fn until(&self, wanted: impl Fn(&Report) -> bool) -> Report {
        let until = Instant::now() + SOON;
        loop {
            let report = self
                .reports
                .recv_timeout(until.saturating_duration_since(Instant::now()))
                .expect("a report");
            if wanted(&report) {
                return report;
            }
            assert!(!matches!(report, Report::Over(_)), "{report:?}");
        }
    }

    fn accepted(&self, id: u64) {
        self.until(|r| *r == Report::Event(Event::Accepted(id)));
    }
}

/// A GET as the receiver makes it: the status line, the headers, the body.
fn get(url: &str, range: Option<&str>) -> (String, String, Vec<u8>) {
    ask("GET", url, range)
}

fn ask(method: &str, url: &str, range: Option<&str>) -> (String, String, Vec<u8>) {
    let (host, path) = url
        .strip_prefix("http://")
        .unwrap()
        .split_once('/')
        .unwrap();
    let Ok(mut stream) = TcpStream::connect(host) else {
        return ("refused".into(), String::new(), Vec::new());
    };
    stream.set_read_timeout(Some(SOON)).unwrap();
    let range = range.map_or(String::new(), |r| format!("Range: {r}\r\n"));
    write!(
        stream,
        "{method} /{path} HTTP/1.1\r\nHost: {host}\r\n{range}\r\n"
    )
    .unwrap();
    let mut answer = Vec::new();
    let _ = stream.read_to_end(&mut answer);
    let Some(end) = answer.windows(4).position(|w| w == b"\r\n\r\n") else {
        return ("cut".into(), String::new(), Vec::new());
    };
    let head = String::from_utf8(answer[..end].to_vec()).unwrap();
    let (status, headers) = head.split_once("\r\n").unwrap();
    let status = status.split(' ').nth(1).unwrap().to_owned();
    (
        status,
        headers.to_ascii_lowercase(),
        answer[end + 4..].to_vec(),
    )
}

fn content(load: &Value) -> String {
    let media = load.get("media").unwrap();
    media
        .get("contentId")
        .and_then(Value::as_str)
        .unwrap()
        .to_owned()
}

#[test]
fn the_receiver_gets_the_music_and_not_the_login() {
    let music = Music::new();
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    phone.agent.play(music.track(1));
    phone.accepted(1);

    let mut everything = String::new();
    let mut load = None;
    while let Ok((message, raw)) = speaker.heard.recv_timeout(Duration::from_millis(300)) {
        everything += &raw;
        if let Payload::Text(text) = message.payload {
            let body = json::parse(&text).unwrap();
            if body.get("type").and_then(Value::as_str) == Some("LOAD") {
                load = Some(body);
            }
        }
    }
    let load = load.expect("a LOAD");
    let Some(Value::Array(images)) = load
        .get("media")
        .and_then(|m| m.get("metadata"))
        .and_then(|m| m.get("images"))
    else {
        panic!("no cover")
    };
    let cover = images[0].get("url").and_then(Value::as_str).unwrap();

    let (status, headers, body) = get(&content(&load), None);
    everything += &headers;
    assert_eq!((status.as_str(), body == song()), ("200", true));
    assert!(headers.contains("content-type: audio/flac"));
    let (status, headers, body) = get(cover, None);
    everything += &headers;
    assert_eq!((status.as_str(), body.as_slice()), ("200", &b"PNG"[..]));

    // Nothing of the server or the account got through, in any of it.
    for private in [
        "alice",
        "5ebe2294",
        "c19b2d",
        &music.port.to_string(),
        "/song",
        "secret",
        "server:",
    ] {
        assert!(
            !everything.contains(private),
            "it got through: {everything}"
        );
    }
}

#[test]
fn an_impostor_gets_nothing() {
    let speaker = Speaker::new(false);
    let phone = Phone::call(&speaker);
    phone.agent.play(Music::new().track(1));
    let over = phone.until(|r| matches!(r, Report::Over(_)));
    assert!(
        matches!(over, Report::Over(Over::Session(End::Refused(_)))),
        "{over:?}"
    );
    let (first, _) = speaker.heard.recv_timeout(SOON).unwrap();
    assert_eq!(first.namespace, device_auth::NAMESPACE);
    assert!(speaker
        .heard
        .recv_timeout(Duration::from_millis(300))
        .is_err());
}

#[test]
fn seeking_asks_the_server_for_that_part() {
    let music = Music::new();
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    phone.agent.play(music.track(1));
    let url = content(&speaker.hears("LOAD"));

    let (status, headers, body) = get(&url, Some("bytes=1000-1999"));
    assert_eq!((status.as_str(), &body[..]), ("206", &song()[1000..2000]));
    assert!(headers.contains("content-range: bytes 1000-1999/300000"));
    assert!(headers.contains("accept-ranges: bytes"));
    let (status, _, body) = get(&url, Some("bytes=299999-"));
    assert_eq!((status.as_str(), body.len()), ("206", 1));
    // Past the end: told so, without what the server says about it.
    let (status, headers, body) = get(&url, Some("bytes=300000-"));
    assert_eq!((status.as_str(), body.len()), ("416", 0));
    assert!(headers.contains("content-range: bytes */300000"));
    // Something odd is asked for whole.
    let (status, _, _) = get(&url, Some("bytes=0-1,5-6\r\nX: y"));
    assert_eq!(status, "200");
    let (status, headers, body) = ask("HEAD", &url, None);
    assert_eq!((status.as_str(), body.len()), ("200", 0));
    assert!(headers.contains("content-length: 300000"));
}

#[test]
fn what_is_not_audio_is_not_passed_on() {
    let music = Music::new();
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    let play = |id, url: String| {
        phone.agent.play(Track {
            url,
            ..music.track(id)
        });
        let url = content(&speaker.hears("LOAD"));
        phone.accepted(id);
        url
    };
    let wrong_login = play(1, format!("http://127.0.0.1:{}/song?u=bob", music.port));
    assert_eq!(get(&wrong_login, None).0, "502");
    let (_, _, body) = get(&wrong_login, None);
    assert!(body.is_empty());
    // A redirect to another host would take the login there.
    assert_eq!(get(&play(2, music.url("/elsewhere")), None).0, "502");
    assert_eq!(get(&play(3, music.url("/moved")), None).2, song());
    assert_eq!(get(&play(4, "http://127.0.0.1:1/x".into()), None).0, "502");
    // Without a length the end is marked instead.
    let (_, headers, body) = get(&play(5, music.url("/endless")), None);
    assert!(headers.contains("transfer-encoding: chunked"));
    assert!(body.ends_with(b"\r\n0\r\n\r\n"));
}

#[test]
fn an_address_works_for_as_long_as_its_track() {
    let music = Music::new();
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    phone.agent.play(music.track(1));
    let first = content(&speaker.hears("LOAD"));
    phone.accepted(1);
    assert_eq!(get(&first, None).0, "200");
    phone.agent.play(music.track(2));
    let second = content(&speaker.hears("LOAD"));
    phone.accepted(2);
    assert_ne!(first, second);
    assert_eq!(get(&first, None).0, "404");
    assert_eq!(get(&second, None).0, "200");

    let guess = second.replace(&second[second.len() - 4..], "0000");
    let asked = music.asked.lock().unwrap().len();
    for url in [guess.as_str(), "x", "/cast/"] {
        let url = if url.starts_with("http") {
            url.to_owned()
        } else {
            format!("{}{url}", &second[..second.find("/cast").unwrap() + 1])
        };
        assert_eq!(get(&url, None).0, "404");
    }
    assert_eq!(ask("POST", &second, None).0, "405");
    assert_eq!(music.asked.lock().unwrap().len(), asked);

    phone.agent.tell(Command::Leave);
    speaker.hears("STOP");
    phone.until(|r| *r == Report::Over(Over::Session(End::Left)));
    // Refused, or hung up on when it slipped in while the relay closed.
    let (gone, _, body) = get(&second, None);
    assert!(["refused", "cut"].contains(&gone.as_str()) && body.is_empty());
}

#[test]
fn leaving_cuts_a_download_short() {
    let music = Music::new();
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    phone.agent.play(Track {
        url: music.url("/stuck"),
        ..music.track(1)
    });
    let url = content(&speaker.hears("LOAD"));
    let download = std::thread::spawn(move || get(&url, None));
    let until = Instant::now() + SOON;
    while music.asked.lock().unwrap().is_empty() {
        assert!(Instant::now() < until);
        std::thread::sleep(Duration::from_millis(10));
    }
    drop(phone);
    let began = Instant::now();
    download.join().unwrap();
    assert!(began.elapsed() < Duration::from_secs(5));
}

#[test]
fn the_receiver_hanging_up_ends_the_session() {
    let speaker = Speaker::new(true);
    let phone = Phone::call(&speaker);
    phone.until(|r| matches!(r, Report::Event(Event::Ready { .. })));
    phone.agent.play(Music::new().track(1));
    phone.until(|r| {
        matches!(
            r,
            Report::Event(Event::Playback {
                state: Playback::Playing,
                ..
            })
        )
    });
    // The far end is dropped once nobody listens to what it hears.
    let Speaker { heard, say, .. } = speaker;
    drop(heard);
    let nudge = Message {
        source: "receiver-0".into(),
        destination: "sender-0".into(),
        namespace: "urn:x-cast:com.google.cast.tp.heartbeat".into(),
        payload: Payload::Text("{\"type\":\"PING\"}".into()),
    };
    say.send(nudge).unwrap();
    phone.until(|r| *r == Report::Over(Over::Session(End::Lost)));
}

#[test]
fn a_silent_or_foreign_server_is_not_a_receiver() {
    // Speaks something else than TLS.
    let music = Music::new();
    let (tell, reports) = mpsc::channel();
    let address = SocketAddrV4::new([127, 0, 0, 1].into(), music.port);
    let _agent = Agent::open_here(static_roots(), address, None, move |report| {
        let _ = tell.send(report);
    })
    .unwrap();
    // It waits for a request that never ends; closing it is up to us.
    assert!(matches!(
        reports.recv_timeout(Duration::from_secs(15)),
        Ok(Report::Over(Over::Unreachable))
    ));
}

#[test]
fn only_addresses_on_this_network_are_called() {
    for address in [
        [8, 8, 8, 8],
        [100, 64, 0, 1],
        [127, 0, 0, 1],
        [224, 0, 0, 1],
    ] {
        let (tell, reports) = mpsc::channel();
        let _agent = Agent::open(
            SocketAddrV4::new(address.into(), 8009),
            None,
            move |report| {
                let _ = tell.send(report);
            },
        );
        assert_eq!(reports.recv_timeout(SOON), Ok(Report::Over(Over::NotLocal)));
    }
}
