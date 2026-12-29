//! Covers as the app loads them, from a server that is slow, broken or gone.

use std::io::{Cursor, Read};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;

use super::super::client::{Account, File};
use super::*;

const JPEG: &[u8] = b"\xFF\xD8\xFF\xE0 a cover";

fn path(text: &str) -> DavPath {
    DavPath::parse(text).unwrap()
}

/// The status and the body the app gets.
fn get(url: &str) -> (String, Vec<u8>) {
    ask("GET", url)
}

fn ask(method: &str, url: &str) -> (String, Vec<u8>) {
    let (address, target) = url["http://".len()..].split_once('/').unwrap();
    let mut app = TcpStream::connect(address).unwrap();
    write!(app, "{method} /{target} HTTP/1.1\r\nHost: x\r\n\r\n").unwrap();
    let mut all = Vec::new();
    let _ = app.read_to_end(&mut all);
    let Some(end) = all.windows(4).position(|w| w == b"\r\n\r\n") else {
        return (String::new(), all);
    };
    let body = all.split_off(end + 4);
    let head = String::from_utf8(all).unwrap();
    let status = head.split_whitespace().nth(1).unwrap().to_owned();
    (status, body)
}

fn covers(fetch: impl Fn(&DavPath) -> Result<Vec<u8>, Problem> + Send + Sync + 'static) -> Covers {
    Covers::start(Box::new(fetch)).unwrap()
}

#[test]
fn a_cover_is_loaded_without_the_app_knowing_the_server() {
    let covers = covers(|path| {
        assert_eq!(path.name(), "cover #1?.jpg");
        Ok(JPEG.to_vec())
    });
    let url = covers.url(&path("A%20B/cover%20%231%3F.jpg"));
    assert!(url.starts_with("http://127.0.0.1:"), "{url}");
    assert_eq!(get(&url), ("200".into(), JPEG.to_vec()));
    assert_eq!(ask("HEAD", &url), ("200".into(), Vec::new()));
    // The app keeps what it loads by its address.
    assert_eq!(covers.url(&path("A%20B/cover%20%231%3F.jpg")), url);
}

#[test]
fn only_who_was_given_an_address_gets_a_cover() {
    let covers = covers(|_| Ok(JPEG.to_vec()));
    let url = covers.url(&path("a.jpg"));
    let (rest, _) = url.rsplit_once('/').unwrap();
    let (server, token) = rest.rsplit_once('/').unwrap();
    for wrong in [
        format!("{server}/a.jpg"),
        format!("{server}/{}/a.jpg", "0".repeat(token.len())),
        format!("{server}/{token}a.jpg"),
        format!("{server}/{token}/../a.jpg"),
    ] {
        assert_eq!(get(&wrong).0, "404", "{wrong}");
    }
}

#[test]
fn what_is_no_image_is_no_cover() {
    for (bytes, status) in [
        (&b"<html>Sign in</html>"[..], "404"),
        (b"", "404"),
        (b"\x89PNG\r\n", "200"),
        (b"RIFF\0\0\0\0WEBPVP8 ", "200"),
        (b"RIFF\0\0\0\0WAVEfmt ", "404"),
    ] {
        let covers = covers(move |_| Ok(bytes.to_vec()));
        assert_eq!(get(&covers.url(&path("a.jpg"))).0, status, "{bytes:?}");
    }
}

#[test]
fn a_failure_is_asked_about_again_and_a_missing_cover_is_not() {
    let asked = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&asked);
    let covers = covers(move |path| {
        let before = count.fetch_add(1, Ordering::SeqCst);
        match path.name().as_str() {
            "missing.jpg" => Err(Problem::Missing),
            "broken.jpg" => panic!("injected"),
            _ if before == 0 => Err(Problem::TimedOut),
            _ => Ok(JPEG.to_vec()),
        }
    });
    let url = covers.url(&path("a.jpg"));
    assert_eq!(get(&url).0, "502");
    for _ in 0..3 {
        assert_eq!(get(&url).0, "200");
    }
    assert_eq!(asked.load(Ordering::SeqCst), 2);
    for _ in 0..3 {
        assert_eq!(get(&covers.url(&path("missing.jpg"))).0, "404");
    }
    assert_eq!(asked.load(Ordering::SeqCst), 3);
    // A cover that breaks the core takes no other with it.
    for _ in 0..5 {
        assert_eq!(get(&covers.url(&path("broken.jpg"))).0, "502");
    }
    assert_eq!(get(&url).0, "200");
}

#[test]
fn a_page_of_albums_is_fetched_a_few_at_a_time_and_each_once() {
    let (now, most, all) = (
        Arc::new(AtomicUsize::new(0)),
        Arc::new(AtomicUsize::new(0)),
        Arc::new(AtomicUsize::new(0)),
    );
    let (n, m, a) = (Arc::clone(&now), Arc::clone(&most), Arc::clone(&all));
    let covers = covers(move |_| {
        m.fetch_max(n.fetch_add(1, Ordering::SeqCst) + 1, Ordering::SeqCst);
        std::thread::sleep(Duration::from_millis(5));
        a.fetch_add(1, Ordering::SeqCst);
        n.fetch_sub(1, Ordering::SeqCst);
        Ok(JPEG.to_vec())
    });
    std::thread::scope(|threads| {
        for number in 0..60 {
            // Each twice, once to show it and once to keep it.
            let url = covers.url(&path(&format!("{}.jpg", number / 2)));
            threads.spawn(move || assert_eq!(get(&url).0, "200"));
        }
    });
    assert_eq!(most.load(Ordering::SeqCst), FETCHES);
    let all = all.load(Ordering::SeqCst);
    assert!((30..45).contains(&all), "{all}");
}

#[test]
fn covers_kept_for_a_moment_take_no_more_room_than_they_may() {
    let mut state = State::default();
    let image = |bytes: usize| -> Image { Ok(Arc::new(vec![0; bytes])) };
    for number in 0..20 {
        state.keep(&number.to_string(), &image(10));
    }
    assert_eq!(state.kept.len(), KEPT);
    state.keep("large", &image(KEPT_BYTES - 5));
    assert_eq!(state.kept.len(), 1);
    state.keep("larger", &image(KEPT_BYTES + 5));
    let names: Vec<&str> = state.kept.iter().map(|kept| kept.name.as_str()).collect();
    assert_eq!(names, ["larger"]);
}

#[test]
fn a_cover_that_may_have_been_replaced_is_fetched_again() {
    let asked = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&asked);
    let desk = Desk::new(Box::new(move |_| {
        Ok(vec![count.fetch_add(1, Ordering::SeqCst) as u8])
    }));
    let get = || desk.get(&path("a.jpg"), || false).unwrap()[0];
    assert_eq!((get(), get()), (0, 0));
    lock(&desk.state).kept[0].since -= KEPT_FOR;
    assert_eq!((get(), get()), (1, 1));
}

#[test]
fn signing_out_ends_covers_that_wait() {
    let (started, starts) = mpsc::channel();
    let (go, gone) = mpsc::channel::<()>();
    let (started, gone) = (Mutex::new(started), Mutex::new(gone));
    let covers = covers(move |_| {
        lock(&started).send(()).unwrap();
        let _ = lock(&gone).recv_timeout(Duration::from_secs(5));
        Ok(JPEG.to_vec())
    });
    let url = covers.url(&path("a.jpg"));
    let waits = {
        let url = url.clone();
        std::thread::spawn(move || get(&url))
    };
    starts.recv().unwrap();
    drop(covers);
    let (status, body) = waits.join().unwrap();
    assert!(status != "200" && body.is_empty(), "{status}");
    drop(go);
    let address = url["http://".len()..].split_once('/').unwrap().0;
    assert!(TcpStream::connect(address).is_err());
}

#[test]
fn a_cover_is_not_fetched_for_an_account_that_was_left() {
    let desk = Desk::new(Box::new(|_| panic!("asked the server")));
    assert_eq!(
        desk.get(&path("a.jpg"), || true),
        Err("503 Service Unavailable")
    );

    let account = Account {
        address: "http://127.0.0.1:9/dav".into(),
        login: None,
        allow_cleartext: true,
        pinned_certificate: None,
    };
    let server = Arc::new(super::super::running::Server::new(account));
    let url = server.cover_url(&path("a.jpg")).unwrap();
    // Nobody is there, but the address is.
    assert_eq!(get(&url).0, "502");
    server.close();
    let address = url["http://".len()..].split_once('/').unwrap().0;
    assert!(TcpStream::connect(address).is_err());
    assert_eq!(server.cover_url(&path("a.jpg")), None);
}

#[test]
fn no_more_connections_are_served_than_agreed() {
    let here = Ipv4Addr::LOCALHOST;
    let (go, gone) = mpsc::channel::<()>();
    let gone = Mutex::new(gone);
    let server = LocalServer::start(here, here, 2, move |mut to, _| {
        let _ = lock(&gone).recv();
        to.write_all(b"served")
    })
    .unwrap();
    let mut held: Vec<TcpStream> = (0..3)
        .map(|_| TcpStream::connect(server.address()).unwrap())
        .collect();
    // The third is hung up on while the others still wait.
    let mut answer = Vec::new();
    let _ = held.pop().unwrap().read_to_end(&mut answer);
    assert_eq!(answer, b"");
    drop(go);
    for mut one in held {
        let mut answer = Vec::new();
        one.read_to_end(&mut answer).unwrap();
        assert_eq!(answer, b"served");
    }
}

/// A server that has one file, and says it is `size` long.
struct Shelf(Vec<u8>, Option<u64>);

impl Files for Shelf {
    fn read_file(&self, _: &DavPath, _: u64, _: Option<u64>) -> Result<File, NoFile> {
        Ok(File {
            body: Box::new(Cursor::new(self.0.clone())),
            size: self.1,
            etag: None,
            modified: None,
            content_type: None,
            is_part: false,
        })
    }
}

#[test]
fn an_image_is_read_whole_or_not_at_all() {
    let read = |bytes: usize, size| fetch(&Shelf(vec![1; bytes], size), &path("a.jpg"));
    assert_eq!(read(10, Some(10)).map(|i| i.len()), Ok(10));
    assert_eq!(read(10, None).map(|i| i.len()), Ok(10));
    assert_eq!(read(10, Some(11)), Err(Problem::Unreachable));
    let largest = LARGEST as usize;
    assert_eq!(read(largest, None).map(|i| i.len()), Ok(largest));
    assert_eq!(read(largest + 1, None), Err(Problem::Missing));
    // A song without one.
    let song = fetch(&Shelf(vec![0; 10], Some(10)), &path("a.mp3"));
    assert_eq!(song, Err(Problem::Missing));
}
