//! The part of the agent the receiver downloads from.
//!
//! A receiver fetches what it plays by itself, so whatever address it is
//! given is an address it (and Google, whose software it runs) knows. A music
//! server's stream address carries the account's login. So the receiver gets
//! `http://<this device>:<port>/cast/<random token>` instead, and this small
//! HTTP server fetches the real thing and passes it on. Covers go the same
//! way: their address would name the server.
//!
//! A token stands for one track or one cover and works until the agent takes
//! it back, which it does when the receiver has moved on and at the latest
//! when the session ends: [Relay::drop] closes everything at once.

use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, Shutdown, SocketAddr, SocketAddrV4, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use ring::rand::{SecureRandom, SystemRandom};

use crate::http;

/// How many downloads may run at once. A receiver has one or two going; this
/// keeps anything else on the network from using the device up.
const MAX_CONNECTIONS: usize = 16;
const MAX_REQUEST: u64 = 8 * 1024;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
/// How long the music server may take to start answering.
const HEAD_TIMEOUT: Duration = Duration::from_secs(20);
/// How long it may then go quiet. Time the receiver isn't reading, because it
/// is paused say, doesn't count.
const STALL_TIMEOUT: Duration = Duration::from_secs(30);
const MAX_REDIRECTS: usize = 3;
const CHUNK: usize = 64 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Audio,
    Cover,
}

struct Published {
    /// The handoff it belongs to.
    item: u64,
    kind: Kind,
    /// The real address, login and all. Never leaves this file.
    upstream: String,
    content_type: String,
}

struct Shared {
    listener: TcpListener,
    published: Mutex<HashMap<String, Arc<Published>>>,
    connections: Mutex<HashMap<u64, TcpStream>>,
    next_connection: AtomicU64,
    closed: AtomicBool,
    agent: ureq::Agent,
}

pub struct Relay {
    shared: Arc<Shared>,
    address: SocketAddrV4,
}

/// Locks, also after a thread died holding the lock: what is in there is
/// still whole.
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|broken| broken.into_inner())
}

impl Relay {
    /// Listens on `address`, which is this device's end of its connection to
    /// the receiver: the one address that receiver can surely reach, and not
    /// mobile data or a VPN.
    pub fn start(address: Ipv4Addr) -> io::Result<Self> {
        let listener = TcpListener::bind(SocketAddrV4::new(address, 0))?;
        let SocketAddr::V4(address) = listener.local_addr()? else {
            return Err(io::ErrorKind::AddrNotAvailable.into());
        };
        let shared = Arc::new(Shared {
            listener,
            published: Mutex::default(),
            connections: Mutex::default(),
            next_connection: AtomicU64::new(0),
            closed: AtomicBool::new(false),
            agent: agent(),
        });
        let accepting = Arc::clone(&shared);
        std::thread::Builder::new()
            .name("linthra-relay".into())
            .spawn(move || accept(&accepting))?;
        Ok(Relay { shared, address })
    }

    /// Makes `upstream` available to whoever knows the address this answers.
    /// None when the system has no randomness to make one with.
    pub fn publish(
        &self,
        item: u64,
        kind: Kind,
        upstream: String,
        content_type: String,
    ) -> Option<String> {
        let mut random = [0u8; 32];
        SystemRandom::new().fill(&mut random).ok()?;
        let token: String = random.iter().map(|byte| format!("{byte:02x}")).collect();
        let url = format!("http://{}/cast/{token}", self.address);
        let published = Published {
            item,
            kind,
            upstream,
            content_type,
        };
        lock(&self.shared.published).insert(token, Arc::new(published));
        Some(url)
    }

    /// Takes back everything published for `item`.
    pub fn withdraw(&self, item: u64) {
        lock(&self.shared.published).retain(|_, published| published.item != item);
    }

    /// Takes back everything but `item`.
    pub fn keep_only(&self, item: u64) {
        lock(&self.shared.published).retain(|_, published| published.item == item);
    }
}

impl Drop for Relay {
    fn drop(&mut self) {
        self.shared.closed.store(true, Ordering::SeqCst);
        lock(&self.shared.published).clear();
        for connection in lock(&self.shared.connections).values() {
            let _ = connection.shutdown(Shutdown::Both);
        }
        self.shared.agent.clone().shutdown();
        // Wakes the listener, which then sees it is closed. Both ways: a
        // device that lost its Wi-Fi can't connect to itself there any more.
        stop_listening(&self.shared.listener);
        let _ = TcpStream::connect_timeout(&self.address.into(), Duration::from_secs(1));
    }
}

#[cfg(unix)]
fn stop_listening(listener: &TcpListener) {
    use std::os::fd::AsRawFd;
    // SAFETY: the descriptor belongs to `listener`, which outlives the call.
    unsafe { libc::shutdown(listener.as_raw_fd(), libc::SHUT_RDWR) };
}

#[cfg(not(unix))]
fn stop_listening(_: &TcpListener) {}

fn agent() -> ureq::Agent {
    ureq::Agent::config_builder()
        .tls_config(http::platform_tls())
        .http_status_as_error(false)
        // Followed here instead, so a server can't send the login elsewhere.
        .max_redirects(0)
        .max_redirects_will_error(false)
        .timeout_connect(Some(CONNECT_TIMEOUT))
        .timeout_recv_response(Some(HEAD_TIMEOUT))
        .timeout_per_read(Some(STALL_TIMEOUT))
        .build()
        .into()
}

fn accept(shared: &Arc<Shared>) {
    for connection in shared.listener.incoming() {
        if shared.closed.load(Ordering::SeqCst) {
            return;
        }
        let Ok(connection) = connection else {
            // Out of file descriptors, most likely: let some go first.
            std::thread::sleep(Duration::from_millis(100));
            continue;
        };
        let Ok(handle) = connection.try_clone() else {
            continue;
        };
        let id = shared.next_connection.fetch_add(1, Ordering::Relaxed);
        {
            let mut connections = lock(&shared.connections);
            // Checked under the lock [Relay::drop] closes them under, so none
            // is left open behind it.
            if shared.closed.load(Ordering::SeqCst) {
                return;
            }
            if connections.len() >= MAX_CONNECTIONS {
                continue;
            }
            connections.insert(id, handle);
        }
        let open = Open {
            id,
            shared: Arc::clone(shared),
        };
        let _ = std::thread::Builder::new()
            .name("linthra-relay-get".into())
            .spawn(move || {
                // An error here is a receiver that hung up, or a server that
                // did; either way the connection just ends.
                let _ = serve(&connection, &open.shared);
                let _ = connection.shutdown(Shutdown::Both);
            });
    }
}

/// A connection's place in the list, given up when its thread is done.
struct Open {
    id: u64,
    shared: Arc<Shared>,
}

impl Drop for Open {
    fn drop(&mut self) {
        lock(&self.shared.connections).remove(&self.id);
    }
}

struct Request {
    head_only: bool,
    token: String,
    range: Option<String>,
    chunked_ok: bool,
}

/// Reads a request, or answers the status that refuses it.
fn read_request(connection: &TcpStream) -> io::Result<Result<Request, &'static str>> {
    connection.set_read_timeout(Some(REQUEST_TIMEOUT))?;
    let mut lines = BufReader::new(connection.take(MAX_REQUEST));
    let mut line = |out: &mut String| -> io::Result<()> {
        out.clear();
        lines.read_line(out)?;
        match out.strip_suffix('\n') {
            None => Err(io::ErrorKind::UnexpectedEof.into()),
            Some(text) => {
                let length = text.trim_end_matches('\r').len();
                out.truncate(length);
                Ok(())
            }
        }
    };
    let mut text = String::new();
    line(&mut text)?;
    let mut parts = text.split(' ');
    let (method, target, version) = (parts.next(), parts.next(), parts.next());
    let head_only = method == Some("HEAD");
    let is_read = head_only || method == Some("GET");
    let token = target
        .and_then(|target| target.strip_prefix("/cast/"))
        .map(str::to_owned);
    let chunked_ok = version == Some("HTTP/1.1");

    let mut range = None;
    loop {
        line(&mut text)?;
        if text.is_empty() {
            break;
        }
        if let Some((name, value)) = text.split_once(':') {
            if name.eq_ignore_ascii_case("range") && is_byte_range(value.trim()) {
                range = Some(value.trim().to_owned());
            }
        }
    }
    if !is_read {
        return Ok(Err("405 Method Not Allowed"));
    }
    Ok(match token {
        None => Err("404 Not Found"),
        Some(token) => Ok(Request {
            head_only,
            token,
            range,
            chunked_ok,
        }),
    })
}

/// Whether `value` is one plain byte range, the only kind that is passed on.
fn is_byte_range(value: &str) -> bool {
    let digits = |text: &str| text.len() < 20 && text.bytes().all(|b| b.is_ascii_digit());
    value
        .strip_prefix("bytes=")
        .and_then(|range| range.split_once('-'))
        .is_some_and(|(from, to)| digits(from) && digits(to) && !(from.is_empty() && to.is_empty()))
}

fn serve(connection: &TcpStream, shared: &Shared) -> io::Result<()> {
    let request = match read_request(connection)? {
        Ok(request) => request,
        Err(status) => return refuse(connection, status),
    };
    let Some(published) = lock(&shared.published).get(&request.token).cloned() else {
        return refuse(connection, "404 Not Found");
    };
    let Some(answer) = fetch(&shared.agent, &published, &request) else {
        return refuse(connection, "502 Bad Gateway");
    };
    pass_on(connection, &published, &request, answer)
}

/// An answer with nothing in it: the receiver learns that it can't have this,
/// not what the server said.
fn refuse(mut connection: &TcpStream, status: &str) -> io::Result<()> {
    write!(
        connection,
        "HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    )
}

type Answer = ureq::http::Response<ureq::Body>;

fn header<'a>(answer: &'a Answer, name: &str) -> Option<&'a str> {
    answer.headers().get(name)?.to_str().ok()
}

/// Asks the server for what was published. None when there is no answer that
/// can be passed on.
fn fetch(agent: &ureq::Agent, published: &Published, request: &Request) -> Option<Answer> {
    let mut url = published.upstream.clone();
    for _ in 0..=MAX_REDIRECTS {
        let mut call = if request.head_only {
            agent.head(&url)
        } else {
            agent.get(&url)
        }
        .header("accept-encoding", "identity");
        if let Some(range) = &request.range {
            call = call.header("range", range);
        }
        let answer = call.call().ok()?;
        if !answer.status().is_redirection() {
            return is_usable(published.kind, &answer).then_some(answer);
        }
        url = redirected(&url, header(&answer, "location")?)?;
    }
    None
}

/// Where `location` leads from `url`, when that is the same host and doesn't
/// give up TLS.
fn redirected(url: &str, location: &str) -> Option<String> {
    let from: ureq::http::Uri = url.parse().ok()?;
    let (scheme, authority) = (from.scheme_str()?, from.authority()?);
    let target = if location.starts_with("//") {
        format!("{scheme}:{location}")
    } else if location.starts_with('/') {
        format!("{scheme}://{authority}{location}")
    } else if location.contains("://") {
        location.to_owned()
    } else {
        let folder = from
            .path()
            .rsplit_once('/')
            .map_or("", |(folder, _)| folder);
        format!("{scheme}://{authority}{folder}/{location}")
    };
    let to: ureq::http::Uri = target.parse().ok()?;
    let same_host = from.host()?.eq_ignore_ascii_case(to.host()?);
    let as_safe = to.scheme() == from.scheme() || to.scheme_str() == Some("https");
    (same_host && as_safe).then_some(target)
}

/// Whether an answer is what was asked for. A login page, or a server's
/// "wrong password" with status 200, is not.
fn is_usable(kind: Kind, answer: &Answer) -> bool {
    match answer.status().as_u16() {
        416 => return true,
        200 | 206 => {}
        _ => return false,
    }
    if !matches!(header(answer, "content-encoding"), None | Some("identity")) {
        return false;
    }
    let content_type = header(answer, "content-type").map(media_type);
    match (kind, content_type) {
        (_, None) => true,
        (Kind::Cover, Some(content_type)) => {
            content_type.starts_with("image/") || content_type == "application/octet-stream"
        }
        (Kind::Audio, Some(content_type)) => {
            let is_document = content_type.starts_with("text/")
                || content_type.ends_with("json")
                || content_type.ends_with("xml");
            !is_document
        }
    }
}

/// `Audio/FLAC; charset=x` as `audio/flac`.
fn media_type(content_type: &str) -> String {
    let essence = content_type.split(';').next().unwrap_or("");
    essence.trim().to_ascii_lowercase()
}

fn pass_on(
    mut connection: &TcpStream,
    published: &Published,
    request: &Request,
    answer: Answer,
) -> io::Result<()> {
    let status = answer.status().as_u16();
    let mut head = match status {
        206 => "HTTP/1.1 206 Partial Content\r\n".to_owned(),
        416 => "HTTP/1.1 416 Range Not Satisfiable\r\n".to_owned(),
        _ => "HTTP/1.1 200 OK\r\n".to_owned(),
    };
    let mut add = |name: &str, value: &str| head += &format!("{name}: {value}\r\n");
    add("Connection", "close");
    add("Cache-Control", "no-store");
    if let Some(range) = header(&answer, "content-range") {
        add("Content-Range", range);
    }
    if status == 416 {
        // Its body can quote the request, login included.
        add("Content-Length", "0");
        head += "\r\n";
        return connection.write_all(head.as_bytes());
    }
    let content_type = header(&answer, "content-type").unwrap_or(&published.content_type);
    // The handoff's own type is Linthra's; keep it to one header all the same.
    if !content_type.contains(['\r', '\n']) {
        add("Content-Type", content_type);
    }
    match header(&answer, "accept-ranges") {
        Some(accepts) => add("Accept-Ranges", accepts),
        // It just served one.
        None if status == 206 => add("Accept-Ranges", "bytes"),
        None => {}
    }
    for name in ["ETag", "Last-Modified"] {
        if let Some(value) = header(&answer, name) {
            add(name, value);
        }
    }
    let length = header(&answer, "content-length").map(str::to_owned);
    let chunked = length.is_none() && request.chunked_ok && !request.head_only;
    if let Some(length) = &length {
        add("Content-Length", length);
    } else if chunked {
        add("Transfer-Encoding", "chunked");
    }
    head += "\r\n";
    connection.write_all(head.as_bytes())?;
    if request.head_only {
        return Ok(());
    }

    let mut body = answer
        .into_body()
        .into_with_config()
        .limit(u64::MAX)
        .reader();
    let mut buffer = vec![0; CHUNK];
    loop {
        // An error leaves the body short of its announced length, or without
        // its last chunk: the receiver can tell it isn't the end.
        let read = body.read(&mut buffer)?;
        if chunked {
            write!(connection, "{read:x}\r\n")?;
        }
        connection.write_all(&buffer[..read])?;
        if chunked {
            connection.write_all(b"\r\n")?;
        }
        if read == 0 {
            return Ok(());
        }
    }
}
