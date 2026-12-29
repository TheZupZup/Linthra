//! HTTP for the server clients (Phase 2 of docs/development/rust-backend.md).
//!
//! TLS is rustls, with ring as its crypto, and every certificate is checked by
//! the platform's own verifier ([rustls_platform_verifier]): the system CA
//! bundle on Linux (or the one `SSL_CERT_FILE` / `SSL_CERT_DIR` point at),
//! and on Android the system's trust manager, which follows the app's network
//! security config and so trusts the CAs the user installed. Never a root list
//! bundled in the app: a self-hosted server behind a private CA has to keep
//! working.
//!
//! The Subsonic, Jellyfin, Plex and Audiobookshelf clients send their
//! requests through here on Linux and Android (`RustHttpClient` in
//! lib/core/native/). On Android that needs
//! [android::init] first (see android/app/.../NativeTls.kt).
//!
//! Android's cleartext rule (the network security config) applies to the
//! platform's HTTP stack, not to sockets opened here. That config allows
//! plain `http://` app-wide, and so does this: a server on the local network
//! is reached at whatever address it has.

#[cfg(target_os = "android")]
pub mod android;
mod pace;

use std::io::{self, Read};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use ureq::tls::{RootCerts, TlsConfig, TlsProvider};

pub use pace::Pace;

/// How long a whole request may take, the same as the Dart clients' timeout.
pub const TIMEOUT: Duration = Duration::from_secs(20);

/// How long a download may wait for its answer to start, the same as the
/// Dart downloaders' timeout.
pub const DOWNLOAD_HEAD_TIMEOUT: Duration = Duration::from_secs(5 * 60);

/// The largest body read into memory. A library page is a few hundred
/// kilobytes; this only stops a runaway answer.
pub const BODY_LIMIT: u64 = 64 * 1024 * 1024;

/// How many redirects a request follows when it follows any.
const MAX_REDIRECTS: u32 = 10;

/// A request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Request {
    pub method: Method,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    /// Off for a request that must reach the address it names and no other
    /// (one carrying a password in its query, say): a redirect then comes
    /// back as its own 3xx.
    pub follow_redirects: bool,
    pub transfer: Transfer,
}

/// What a request is for, which decides how long it may take and how much
/// of its body is read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Transfer {
    /// An API answer: the whole request within [TIMEOUT], at most
    /// [BODY_LIMIT] of body.
    Answer,
    /// A track saved for offline use: the answer has to start within
    /// [DOWNLOAD_HEAD_TIMEOUT], and the body then takes as long and is as
    /// large as the track is. The caller watches for a body that stalls.
    Download,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Get,
    /// The headers a GET would answer with, and nothing else: how far along
    /// a server is with a stream it prepares.
    Head,
    Post,
    /// Jellyfin clears a favourite and deletes a playlist or its entries
    /// with one.
    Delete,
}

/// An answer, whatever its status.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Response {
    pub status: u16,
    pub content_type: Option<String>,
    pub body: Vec<u8>,
}

/// Why a request got no answer. Says what kind of failure it was and
/// nothing else: the URL, which can carry credentials, is never in it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Failure {
    /// No connection: the host didn't resolve, refused, or dropped it.
    Unreachable,
    /// No answer within [TIMEOUT].
    TimedOut,
    /// The TLS handshake failed: most often a certificate the platform
    /// doesn't trust, or one for another name.
    Insecure,
    /// An answer too large, or one that broke the protocol.
    BadResponse,
    /// The request itself couldn't be made (a malformed URL).
    BadRequest,
}

/// The status line and headers of an answer, its body not read yet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Head {
    pub status: u16,
    /// Names lower-cased, in the order the server sent them.
    pub headers: Vec<(String, String)>,
}

impl Head {
    fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(n, _)| n == name)
            .map(|(_, v)| v.as_str())
    }
}

/// An answer whose body is read as it is wanted, at most [BODY_LIMIT]. Dropping
/// it unread lets go of the connection: a ranged probe of a track a server
/// streams whole anyway reads its headers and stops there.
pub struct Opened {
    pub head: Head,
    body: Box<dyn io::Read + Send>,
}

impl Opened {
    /// Reads the next part of the body into `buf`; 0 at its end.
    pub fn read(&mut self, buf: &mut [u8]) -> Result<usize, Failure> {
        self.body.read(buf).map_err(|e| io_failure(&e))
    }
}

/// Sends `request` and reads its whole answer.
pub fn send(request: &Request) -> Result<Response, Failure> {
    let mut opened = open(request)?;
    let mut body = Vec::new();
    opened
        .body
        .read_to_end(&mut body)
        .map_err(|e| io_failure(&e))?;
    Ok(Response {
        status: opened.head.status,
        content_type: opened.head.header("content-type").map(str::to_string),
        body,
    })
}

/// Whether the server may compress the answer to `request`. JSON shrinks to a
/// sixth or less, which decides whether a library can be listed at all on a
/// slow connection. Not for a file, which is saved or probed as it is.
fn compressible(request: &Request) -> bool {
    let ranged = |(name, _): &(String, String)| name.eq_ignore_ascii_case("range");
    request.transfer == Transfer::Answer && !request.headers.iter().any(ranged)
}

/// A request builder's redirects, timeouts and compression, as `request` asks
/// for.
macro_rules! limits {
    ($builder:expr, $request:expr, $redirects:expr) => {
        match $request.transfer {
            Transfer::Answer => $builder
                .config()
                .max_redirects($redirects)
                .accept_encoding(if compressible($request) { "gzip" } else { "" })
                .build(),
            Transfer::Download => $builder
                .config()
                .max_redirects($redirects)
                .accept_encoding("")
                .timeout_global(None)
                .timeout_recv_response(Some(DOWNLOAD_HEAD_TIMEOUT))
                .build(),
        }
    };
}

/// Sends `request` and reads its answer as far as the headers.
pub fn open(request: &Request) -> Result<Opened, Failure> {
    let agent = agent();
    let redirects = if request.follow_redirects {
        MAX_REDIRECTS
    } else {
        0
    };
    let result = match request.method {
        Method::Get => {
            let mut builder = agent.get(&request.url);
            for (name, value) in &request.headers {
                builder = builder.header(name, value);
            }
            limits!(builder, request, redirects).call()
        }
        Method::Head => {
            let mut builder = agent.head(&request.url);
            for (name, value) in &request.headers {
                builder = builder.header(name, value);
            }
            limits!(builder, request, redirects).call()
        }
        Method::Post => {
            let mut builder = agent.post(&request.url);
            for (name, value) in &request.headers {
                builder = builder.header(name, value);
            }
            limits!(builder, request, redirects).send(request.body.as_deref().unwrap_or_default())
        }
        Method::Delete => {
            let mut builder = agent.delete(&request.url);
            for (name, value) in &request.headers {
                builder = builder.header(name, value);
            }
            let builder = limits!(builder, request, redirects);
            match request.body.as_deref() {
                None | Some([]) => builder.call(),
                Some(body) => builder.force_send_body().send(body),
            }
        }
    };
    let response = result.map_err(|e| failure(&e))?;
    let head = Head {
        status: response.status().as_u16(),
        headers: response
            .headers()
            .iter()
            .filter_map(|(name, value)| {
                Some((
                    name.as_str().to_ascii_lowercase(),
                    value.to_str().ok()?.to_string(),
                ))
            })
            .collect(),
    };
    let limit = match request.transfer {
        Transfer::Answer => BODY_LIMIT,
        Transfer::Download => u64::MAX,
    };
    let body = response
        .into_body()
        .into_with_config()
        .limit(limit)
        .reader();
    Ok(Opened {
        head,
        body: Box::new(body),
    })
}

/// The crypto every TLS connection uses.
pub(crate) fn crypto() -> Arc<rustls::crypto::CryptoProvider> {
    // rustls 0.23.48 deprecates the ring provider in favor of aws-lc-rs
    // (post-quantum key exchange). Linthra stays on ring: aws-lc-rs would
    // need a C toolchain in the Android, Flatpak and F-Droid builds.
    #[allow(deprecated)]
    let provider = rustls::crypto::ring::default_provider();
    Arc::new(provider)
}

/// TLS to a server, whose certificate the platform has to trust.
pub(crate) fn platform_tls() -> TlsConfig {
    TlsConfig::builder()
        .provider(TlsProvider::Rustls)
        .root_certs(RootCerts::PlatformVerifier)
        .unversioned_rustls_crypto_provider(crypto())
        .build()
}

/// The one agent: its connection pool is shared by every request.
fn agent() -> &'static ureq::Agent {
    static AGENT: OnceLock<ureq::Agent> = OnceLock::new();
    AGENT.get_or_init(|| {
        ureq::Agent::config_builder()
            .tls_config(platform_tls())
            // Every status comes back as an answer; the client decides.
            .http_status_as_error(false)
            .max_redirects(MAX_REDIRECTS)
            // A redirect a request doesn't follow comes back as its 3xx.
            .max_redirects_will_error(false)
            .timeout_global(Some(TIMEOUT))
            // As many as a sync has out at once (src/sync_pace.rs): one more
            // would open a connection for each request.
            .max_idle_connections_per_host(6)
            .build()
            .into()
    })
}

pub(crate) fn failure(error: &ureq::Error) -> Failure {
    match error {
        ureq::Error::Timeout(_) => Failure::TimedOut,
        ureq::Error::HostNotFound | ureq::Error::ConnectionFailed => Failure::Unreachable,
        ureq::Error::Tls(_) | ureq::Error::Rustls(_) | ureq::Error::TlsRequired => {
            Failure::Insecure
        }
        ureq::Error::Io(e) => io_failure(e),
        ureq::Error::BadUri(_) | ureq::Error::Http(_) => Failure::BadRequest,
        _ => Failure::BadResponse,
    }
}

/// An I/O error: a TLS failure when rustls is what raised it, which is how a
/// certificate the platform refuses surfaces during the handshake.
fn io_failure(error: &io::Error) -> Failure {
    if error
        .get_ref()
        .is_some_and(|inner| inner.is::<rustls::Error>())
    {
        return Failure::Insecure;
    }
    match error.kind() {
        io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => Failure::TimedOut,
        io::ErrorKind::InvalidData => Failure::BadResponse,
        _ => Failure::Unreachable,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_refused_connection_is_unreachable() {
        // Nothing listens on port 1 of the loopback.
        let request = Request {
            method: Method::Get,
            url: "http://127.0.0.1:1/".into(),
            headers: Vec::new(),
            body: None,
            follow_redirects: true,
            transfer: Transfer::Answer,
        };
        assert_eq!(send(&request), Err(Failure::Unreachable));
    }

    #[test]
    fn a_malformed_url_is_a_bad_request() {
        let request = Request {
            method: Method::Get,
            url: "not a url".into(),
            headers: Vec::new(),
            body: None,
            follow_redirects: true,
            transfer: Transfer::Answer,
        };
        assert_eq!(send(&request), Err(Failure::BadRequest));
    }

    #[test]
    fn a_delete_goes_out_as_one() {
        use std::io::Write;
        use std::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let n = io::Read::read(&mut socket, &mut request).unwrap();
            socket
                .write_all(b"HTTP/1.1 204 No Content\r\ncontent-length: 0\r\n\r\n")
                .unwrap();
            String::from_utf8_lossy(&request[..n]).into_owned()
        });
        let answer = send(&Request {
            method: Method::Delete,
            url: format!("http://127.0.0.1:{port}/Users/u/FavoriteItems/i"),
            headers: vec![("Authorization".into(), "MediaBrowser Token=\"t\"".into())],
            body: Some(Vec::new()),
            follow_redirects: true,
            transfer: Transfer::Answer,
        });
        assert_eq!(answer.map(|r| r.status), Ok(204));
        let seen = server.join().unwrap();
        assert!(
            seen.starts_with("DELETE /Users/u/FavoriteItems/i HTTP/1.1\r\n"),
            "{seen}"
        );
        assert!(seen
            .to_ascii_lowercase()
            .contains("authorization: mediabrowser token=\"t\""));
    }

    #[test]
    fn a_head_goes_out_as_one_and_has_no_body() {
        use std::io::Write;
        use std::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let n = io::Read::read(&mut socket, &mut request).unwrap();
            // The length of what a GET would get: none of it follows.
            socket
                .write_all(
                    b"HTTP/1.1 200 OK\r\naccept-ranges: bytes\r\ncontent-length: 9000\r\n\r\n",
                )
                .unwrap();
            String::from_utf8_lossy(&request[..n]).into_owned()
        });
        let mut opened = open(&Request {
            method: Method::Head,
            url: format!("http://127.0.0.1:{port}/stream"),
            headers: Vec::new(),
            body: None,
            follow_redirects: true,
            transfer: Transfer::Answer,
        })
        .unwrap();
        assert_eq!(opened.head.header("content-length"), Some("9000"));
        assert_eq!(opened.read(&mut [0u8; 16]), Ok(0));
        assert!(server
            .join()
            .unwrap()
            .starts_with("HEAD /stream HTTP/1.1\r\n"));
    }

    /// Serves one answer of `size` bytes, in 64 KiB writes.
    fn serve_body(size: usize) -> u16 {
        use std::io::Write;
        use std::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let _ = io::Read::read(&mut socket, &mut request);
            let head = format!(
                "HTTP/1.1 200 OK\r\ncontent-type: audio/flac\r\ncontent-length: {size}\r\n\r\n"
            );
            socket.write_all(head.as_bytes()).unwrap();
            let chunk = vec![7u8; 64 * 1024];
            let mut left = size;
            while left > 0 {
                let n = left.min(chunk.len());
                if socket.write_all(&chunk[..n]).is_err() {
                    return;
                }
                left -= n;
            }
        });
        port
    }

    fn read_all(transfer: Transfer, port: u16) -> Result<usize, Failure> {
        let mut opened = open(&Request {
            method: Method::Get,
            url: format!("http://127.0.0.1:{port}/track.flac"),
            headers: Vec::new(),
            body: None,
            follow_redirects: true,
            transfer,
        })?;
        let mut buf = vec![0u8; 64 * 1024];
        let mut total = 0;
        loop {
            match opened.read(&mut buf)? {
                0 => return Ok(total),
                n => total += n,
            }
        }
    }

    /// Sends `request` to a server that answers with "songs" gzipped, whatever
    /// it was asked. What the server saw, and the answer.
    fn ask_gzipped(headers: &[(&str, &str)], transfer: Transfer) -> (String, Vec<u8>) {
        use std::io::Write;
        use std::net::TcpListener;

        // gzip.compress(b'songs', mtime=0)
        const SONGS: [u8; 25] = [
            0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0x2b, 0xce, 0xcf, 0x4b,
            0x2f, 0x06, 0x00, 0x9b, 0xb1, 0xec, 0xba, 0x05, 0x00, 0x00, 0x00,
        ];
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let n = io::Read::read(&mut socket, &mut request).unwrap();
            let head = format!(
                "HTTP/1.1 200 OK\r\ncontent-encoding: gzip\r\ncontent-length: {}\r\n\r\n",
                SONGS.len()
            );
            socket.write_all(head.as_bytes()).unwrap();
            socket.write_all(&SONGS).unwrap();
            String::from_utf8_lossy(&request[..n]).to_ascii_lowercase()
        });
        let answer = send(&Request {
            method: Method::Get,
            url: format!("http://127.0.0.1:{port}/Items"),
            headers: headers
                .iter()
                .map(|(n, v)| (n.to_string(), v.to_string()))
                .collect(),
            body: None,
            follow_redirects: true,
            transfer,
        });
        (server.join().unwrap(), answer.unwrap().body)
    }

    #[test]
    fn only_an_answer_read_whole_may_come_compressed() {
        let (seen, body) = ask_gzipped(&[], Transfer::Answer);
        assert!(seen.contains("accept-encoding: gzip"), "{seen}");
        assert_eq!(body, b"songs");
        let (seen, _) = ask_gzipped(&[("Range", "bytes=0-1")], Transfer::Answer);
        assert!(!seen.contains("accept-encoding"), "{seen}");
        let (seen, _) = ask_gzipped(&[], Transfer::Download);
        assert!(!seen.contains("accept-encoding"), "{seen}");
    }

    #[test]
    fn a_download_reads_past_the_answer_limit() {
        // A hi-res FLAC track is well over the limit an API answer gets.
        let size = BODY_LIMIT as usize + 1024 * 1024;
        assert_eq!(read_all(Transfer::Download, serve_body(size)), Ok(size));
        assert!(read_all(Transfer::Answer, serve_body(size)).is_err());
    }

    #[test]
    fn dropping_an_unread_answer_closes_the_connection() {
        // A server that streams a track whatever the request said: once the
        // headers are read and the answer is let go of, the connection has to
        // close, not keep pulling the track.
        use std::io::Write;
        use std::net::TcpListener;
        use std::time::Instant;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let _ = io::Read::read(&mut socket, &mut request);
            socket
                .write_all(b"HTTP/1.1 200 OK\r\ncontent-type: audio/mpeg\r\n\r\n")
                .unwrap();
            let chunk = vec![7u8; 64 * 1024];
            let start = Instant::now();
            let mut sent = 0usize;
            while start.elapsed() < Duration::from_secs(10) {
                if socket.write_all(&chunk).is_err() {
                    return Some(sent);
                }
                sent += chunk.len();
            }
            None
        });
        let mut opened = open(&Request {
            method: Method::Get,
            url: format!("http://127.0.0.1:{port}/"),
            headers: Vec::new(),
            body: None,
            follow_redirects: true,
            transfer: Transfer::Answer,
        })
        .unwrap();
        assert_eq!(opened.head.header("content-type"), Some("audio/mpeg"));
        opened.read(&mut [0u8; 1024]).unwrap();
        drop(opened);
        let sent = server
            .join()
            .unwrap()
            .expect("the connection was kept open");
        // What the socket buffers hold, not the track.
        assert!(sent < 16 * 1024 * 1024, "{sent} bytes went out");
    }
}
