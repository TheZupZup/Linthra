//! The client against a server on the loopback that answers what each test
//! tells it to, and remembers what it was asked.

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};

use super::client::{Account, Client, Login, Problem};
use super::path::DavPath;

const LISTING: &str = "<D:multistatus xmlns:D=\"DAV:\"><D:response><D:href>/dav/</D:href>\
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>\
    <D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>";

/// One request, as it arrived.
#[derive(Debug, Clone)]
struct Asked(String);

impl Asked {
    fn line(&self) -> &str {
        self.0.lines().next().unwrap_or_default()
    }

    fn header(&self, name: &str) -> Option<&str> {
        self.0.lines().skip(1).find_map(|line| {
            let (n, value) = line.split_once(':')?;
            n.eq_ignore_ascii_case(name).then(|| value.trim())
        })
    }
}

struct Server {
    port: u16,
    asked: Arc<Mutex<Vec<Asked>>>,
}

impl Server {
    /// `answer` gets how many requests came before, and the request.
    fn new(answer: impl Fn(usize, &Asked) -> String + Send + 'static) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let asked = Arc::new(Mutex::new(Vec::new()));
        let log = Arc::clone(&asked);
        std::thread::spawn(move || {
            for socket in listener.incoming() {
                let mut socket = socket.unwrap();
                let request = Asked(read_request(&mut socket));
                let before = log.lock().unwrap().len();
                log.lock().unwrap().push(request.clone());
                let _ = socket.write_all(answer(before, &request).as_bytes());
            }
        });
        Server { port, asked }
    }

    fn account(&self) -> Account {
        Account {
            address: format!("http://127.0.0.1:{}/dav", self.port),
            login: Some(Login {
                username: "alice".into(),
                password: "s3cret:é".into(),
            }),
            allow_cleartext: true,
            pinned_certificate: None,
        }
    }

    fn asked(&self) -> Vec<Asked> {
        self.asked.lock().unwrap().clone()
    }
}

fn read_request(socket: &mut TcpStream) -> String {
    let mut bytes = Vec::new();
    let mut part = [0; 4096];
    loop {
        let n = socket.read(&mut part).unwrap_or(0);
        bytes.extend_from_slice(&part[..n]);
        let text = String::from_utf8_lossy(&bytes).into_owned();
        // The document asked with ends every request.
        if n == 0 || text.ends_with("</D:propfind>") {
            return text;
        }
    }
}

fn answer(status: &str, headers: &str, body: &str) -> String {
    format!(
        "HTTP/1.1 {status}\r\n{headers}content-length: {}\r\nconnection: close\r\n\r\n{body}",
        body.len()
    )
}

fn found() -> String {
    answer("207 Multi-Status", "", LISTING)
}

fn unauthorized(challenge: &str) -> String {
    answer(
        "401 Unauthorized",
        &format!("www-authenticate: {challenge}\r\n"),
        "",
    )
}

fn check(account: Account) -> Result<(), Problem> {
    Client::new(account)?.check(&DavPath::default())
}

#[test]
fn a_listing_is_asked_for_with_the_password_in_a_header_only() {
    let server = Server::new(|_, request| {
        if request.header("authorization").is_some() {
            found()
        } else {
            unauthorized("Basic realm=\"NAS\"")
        }
    });
    let client = Client::new(server.account()).unwrap();
    let folder = DavPath::parse("Bon Iver/100% (live)").unwrap();
    client.list(&folder).unwrap();
    client.check(&folder).unwrap();
    let asked = server.asked();
    // Asked once without the password, then never again.
    assert_eq!(asked.len(), 3);
    assert_eq!(asked[0].header("authorization"), None);
    for request in &asked[1..] {
        // printf 's3cret:é' with alice: in front, through base64.
        assert_eq!(
            request.header("authorization"),
            Some("Basic YWxpY2U6czNjcmV0OsOp")
        );
        assert_eq!(
            request.line(),
            "PROPFIND /dav/Bon%20Iver/100%25%20%28live%29/ HTTP/1.1"
        );
        // A listing shrinks to a tenth, which counts on a slow connection.
        assert_eq!(request.header("accept-encoding"), Some("gzip"));
    }
    assert_eq!(asked[1].header("depth"), Some("1"));
    assert_eq!(asked[2].header("depth"), Some("0"));
}

#[test]
fn the_password_never_crosses_plain_http_without_a_yes() {
    let server = Server::new(|_, _| unauthorized("Basic realm=\"NAS\""));
    let account = Account {
        allow_cleartext: false,
        ..server.account()
    };
    assert_eq!(check(account), Err(Problem::Cleartext));
    assert!(server
        .asked()
        .iter()
        .all(|r| r.header("authorization").is_none()));
}

#[test]
fn a_server_open_to_all_needs_no_yes_and_gets_no_password() {
    let server = Server::new(|_, _| found());
    let account = Account {
        allow_cleartext: false,
        ..server.account()
    };
    assert_eq!(check(account), Ok(()));
    let nobody = Account {
        login: None,
        ..server.account()
    };
    assert_eq!(check(nobody), Ok(()));
    assert!(server
        .asked()
        .iter()
        .all(|r| r.header("authorization").is_none()));
}

#[test]
fn a_sign_in_that_fails_says_why() {
    let server = Server::new(|_, _| unauthorized("Digest realm=\"x\", Basic realm=\"x\""));
    assert_eq!(check(server.account()), Err(Problem::LoginRefused));
    // Asked without, then with, and that was the answer: no third try, which
    // could lock the account.
    assert_eq!(server.asked().len(), 2);
    let nobody = Account {
        login: None,
        ..server.account()
    };
    assert_eq!(check(nobody), Err(Problem::LoginNeeded));

    let digest = Server::new(|_, _| unauthorized("Digest realm=\"x\", nonce=\"y\""));
    assert_eq!(check(digest.account()), Err(Problem::LoginUnsupported));
    assert!(digest.asked()[0].header("authorization").is_none());
}

#[test]
fn each_status_is_told_apart() {
    for (status, problem) in [
        ("403 Forbidden", Problem::Forbidden),
        ("404 Not Found", Problem::Missing),
        ("405 Method Not Allowed", Problem::NotWebdav),
        ("501 Not Implemented", Problem::NotWebdav),
        ("200 OK", Problem::NotWebdav),
        ("503 Service Unavailable", Problem::ServerError(503)),
        ("429 Too Many Requests", Problem::ServerError(429)),
        ("304 Not Modified", Problem::Redirected),
    ] {
        let server = Server::new(move |_, _| answer(status, "", ""));
        assert_eq!(check(server.account()), Err(problem), "{status}");
    }
    let page = Server::new(|_, _| answer("207 Multi-Status", "", "<html></html>"));
    assert_eq!(check(page.account()), Err(Problem::NotWebdav));
}

#[test]
fn a_redirect_is_followed_on_the_same_address() {
    let server = Server::new(|before, request| match before {
        0 => unauthorized("Basic"),
        1 => {
            let host = request.header("host").unwrap_or_default();
            let there = format!("location: http://{host}/new/\r\n");
            answer("301 Moved Permanently", &there, "")
        }
        2 => answer("308 Permanent Redirect", "location: /newer/\r\n", ""),
        _ => found(),
    });
    assert_eq!(check(server.account()), Ok(()));
    let lines: Vec<String> = server.asked().iter().map(|r| r.line().to_owned()).collect();
    assert_eq!(lines[2], "PROPFIND /new/ HTTP/1.1");
    assert_eq!(lines[3], "PROPFIND /newer/ HTTP/1.1");
}

#[test]
fn a_redirect_elsewhere_is_refused_and_never_asked() {
    let stranger = Server::new(|_, _| found());
    let port = stranger.port;
    for location in [
        format!("http://127.0.0.1:{port}/dav/"),
        format!("http://localhost:{port}/dav/"),
        format!("//127.0.0.1:{port}/dav/"),
        "https://127.0.0.1/dav/".to_owned(),
        "ftp://127.0.0.1/".to_owned(),
        "not a url".to_owned(),
    ] {
        let header = format!("location: {location}\r\n");
        let server = Server::new(move |before, _| match before {
            0 => unauthorized("Basic"),
            1 => answer("302 Found", &header, ""),
            // Had the way there been taken on this address instead.
            _ => found(),
        });
        assert_eq!(
            check(server.account()),
            Err(Problem::Redirected),
            "{location}"
        );
    }
    assert!(stranger.asked().is_empty());
}

#[test]
fn a_redirect_that_goes_in_circles_ends() {
    let server = Server::new(|_, _| answer("302 Found", "location: /dav/\r\n", ""));
    assert_eq!(check(server.account()), Err(Problem::Redirected));
    assert_eq!(server.asked().len(), 4);
}

#[test]
fn a_file_is_not_a_folder_to_take_music_from() {
    let server = Server::new(|_, _| {
        let body = r#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav</d:href>
            <d:propstat><d:prop><d:resourcetype/></d:prop>
            <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
            </d:response></d:multistatus>"#;
        answer("207 Multi-Status", "", body)
    });
    assert_eq!(check(server.account()), Err(Problem::Missing));
}

#[test]
fn a_connection_that_breaks_mid_listing_is_not_a_listing() {
    let server = Server::new(|_, _| {
        format!(
            "HTTP/1.1 207 Multi-Status\r\ncontent-length: 9000\r\n\r\n{}",
            &LISTING[..120]
        )
    });
    let listed = Client::new(server.account())
        .unwrap()
        .list(&DavPath::default());
    assert!(
        matches!(listed, Err(Problem::Unreachable | Problem::BadAnswer)),
        "{listed:?}"
    );
}

#[test]
fn nobody_listening_is_unreachable() {
    let account = Account {
        address: "http://127.0.0.1:1".into(),
        ..Server::new(|_, _| found()).account()
    };
    assert_eq!(check(account), Err(Problem::Unreachable));
}

#[test]
fn an_address_with_a_password_or_that_is_none_is_refused() {
    let account = Server::new(|_, _| found()).account();
    for address in [
        "https://alice:s3cret@nas.example/dav",
        "https://alice@nas.example/dav",
        "ftp://nas.example",
        "nas.example/dav",
        "https://nas.example/dav?token=1",
        "https://nas.example/a/../b",
        "",
    ] {
        let account = Account {
            address: address.into(),
            ..account.clone()
        };
        assert_eq!(
            Client::new(account).err(),
            Some(Problem::BadAddress),
            "{address}"
        );
    }
}

#[test]
fn a_login_never_prints_itself() {
    let login = Login {
        username: "alice".into(),
        password: "s3cret".into(),
    };
    assert_eq!(format!("{login:?}"), "Login(redacted)");
}

#[test]
fn only_a_nextcloud_is_asked_for_permissions_file_by_file() {
    let told = format!(
        "<D:prop><D:getetag>\"1\"</D:getetag>\
         <p:permissions xmlns:p=\"{}\">RGDNVCK</p:permissions>",
        super::multistatus::OWNCLOUD.0
    );
    for tells in [true, false] {
        let listing = if tells {
            LISTING.replace("<D:prop>", &told)
        } else {
            LISTING.to_owned()
        };
        let server = Server::new(move |_, _| answer("207 Multi-Status", "", &listing));
        let client = Client::new(server.account()).unwrap();
        let root = DavPath::default();
        let itself = client.look_at(&root).unwrap().unwrap();
        assert_eq!(itself.etag_covers_all(), tells);
        client.list(&root).unwrap();
        let asked = server.asked();
        assert!(asked[0].0.contains("oc:permissions"));
        assert_eq!(asked[1].0.contains("oc:permissions"), tells);
    }
}
