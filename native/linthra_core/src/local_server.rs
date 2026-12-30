//! A small HTTP server on this device: what the Chromecast relay
//! (`cast::relay`) and WebDAV playback (`webdav::stream`) answer from.
//!
//! It listens on one address, answers one other machine only, and takes one
//! request a connection. What an address stands for is the caller's to say,
//! by a token nobody can guess.

use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, Shutdown, SocketAddr, SocketAddrV4, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use ring::rand::{SecureRandom, SystemRandom};

/// How many downloads a player may have running at once. It has one or two
/// going; this keeps anything else from using the device up.
pub const PLAYER_CONNECTIONS: usize = 16;
const MAX_REQUEST: u64 = 8 * 1024;

/// Locks, also after a thread died holding the lock: what is in there is
/// still whole.
pub fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|broken| broken.into_inner())
}

/// Something nobody can guess, for the path of an address. None when the
/// system has no randomness to make one with.
pub fn token() -> Option<String> {
    let mut random = [0u8; 32];
    SystemRandom::new().fill(&mut random).ok()?;
    Some(random.iter().map(|byte| format!("{byte:02x}")).collect())
}

/// A connection, and the item it downloads once known.
struct Connection {
    socket: TcpStream,
    item: Option<u64>,
}

struct Shared {
    listener: TcpListener,
    /// The only address that is served.
    client: Ipv4Addr,
    most: usize,
    connections: Mutex<HashMap<u64, Connection>>,
    next_connection: AtomicU64,
    closed: AtomicBool,
}

pub struct LocalServer {
    shared: Arc<Shared>,
    address: SocketAddrV4,
}

impl LocalServer {
    /// Listens on `address`, for `client` alone, with `most` connections at a
    /// time. `serve` answers each
    /// connection on a thread of its own; an error there is a client that hung
    /// up, or a server behind it that did, and the connection just ends.
    pub fn start(
        address: Ipv4Addr,
        client: Ipv4Addr,
        most: usize,
        serve: impl Fn(&TcpStream, &Open) -> io::Result<()> + Send + Sync + 'static,
    ) -> io::Result<Self> {
        let listener = TcpListener::bind(SocketAddrV4::new(address, 0))?;
        let SocketAddr::V4(address) = listener.local_addr()? else {
            return Err(io::ErrorKind::AddrNotAvailable.into());
        };
        let shared = Arc::new(Shared {
            listener,
            client,
            most,
            connections: Mutex::default(),
            next_connection: AtomicU64::new(0),
            closed: AtomicBool::new(false),
        });
        let accepting = Arc::clone(&shared);
        let serve = Arc::new(serve);
        std::thread::Builder::new()
            .name("linthra-relay".into())
            .spawn(move || accept(&accepting, &serve))?;
        Ok(LocalServer { shared, address })
    }

    pub fn address(&self) -> SocketAddrV4 {
        self.address
    }

    #[cfg(test)]
    pub fn open_connections(&self) -> usize {
        lock(&self.shared.connections).len()
    }

    /// Stops listening and ends every download.
    pub fn close(&self) {
        if self.shared.closed.swap(true, Ordering::SeqCst) {
            return;
        }
        for connection in lock(&self.shared.connections).values() {
            let _ = connection.socket.shutdown(Shutdown::Both);
        }
        // Wakes the listener, which then sees it is closed. Both ways: a
        // device that lost its Wi-Fi can't connect to itself there any more.
        stop_listening(&self.shared.listener);
        let _ = TcpStream::connect_timeout(&self.address.into(), Duration::from_secs(1));
    }

    /// Ends the downloads of the items `ends` is true for.
    pub fn cut(&self, ends: impl Fn(u64) -> bool) {
        for connection in lock(&self.shared.connections).values() {
            if connection.item.is_some_and(&ends) {
                let _ = connection.socket.shutdown(Shutdown::Both);
            }
        }
    }
}

impl Drop for LocalServer {
    fn drop(&mut self) {
        self.close();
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

fn accept<S>(shared: &Arc<Shared>, serve: &Arc<S>)
where
    S: Fn(&TcpStream, &Open) -> io::Result<()> + Send + Sync + 'static,
{
    loop {
        let connection = shared.listener.accept();
        if shared.closed.load(Ordering::SeqCst) {
            return;
        }
        let Ok((connection, from)) = connection else {
            // Out of file descriptors, most likely: let some go first.
            std::thread::sleep(Duration::from_millis(100));
            continue;
        };
        if from.ip() != shared.client {
            continue;
        }
        let Ok(socket) = connection.try_clone() else {
            continue;
        };
        let id = shared.next_connection.fetch_add(1, Ordering::Relaxed);
        {
            let mut connections = lock(&shared.connections);
            // Checked under the lock [LocalServer::close] closes them under, so
            // none is left open behind it.
            if shared.closed.load(Ordering::SeqCst) {
                return;
            }
            if connections.len() >= shared.most {
                continue;
            }
            connections.insert(id, Connection { socket, item: None });
        }
        let open = Open {
            id,
            shared: Arc::clone(shared),
        };
        let serve = Arc::clone(serve);
        let _ = std::thread::Builder::new()
            .name("linthra-relay-get".into())
            .spawn(move || {
                let _ = serve(&connection, &open);
                let _ = connection.shutdown(Shutdown::Both);
            });
    }
}

/// A connection's place in the list, given up when its thread is done.
pub struct Open {
    id: u64,
    shared: Arc<Shared>,
}

impl Open {
    /// Says that this connection downloads `item` from now on. False when it
    /// was ended meanwhile.
    pub fn downloads(&self, item: u64) -> bool {
        match lock(&self.shared.connections).get_mut(&self.id) {
            Some(connection) => {
                connection.item = Some(item);
                true
            }
            None => false,
        }
    }

    /// Whether the server it came to is no more.
    pub fn is_closed(&self) -> bool {
        self.shared.closed.load(Ordering::SeqCst)
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        lock(&self.shared.connections).remove(&self.id);
    }
}

pub struct Request {
    pub head_only: bool,
    /// The path asked for, with its slash.
    pub target: String,
    /// The value of a `Range` header, if it is one plain byte range.
    pub range: Option<String>,
    pub chunked_ok: bool,
}

/// Reads until a moment, however slowly the bytes come in.
struct Until<'a> {
    socket: &'a TcpStream,
    end: Instant,
}

impl Read for Until<'_> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        let left = self.end.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(io::ErrorKind::TimedOut.into());
        }
        self.socket.set_read_timeout(Some(left))?;
        self.socket.read(buffer)
    }
}

/// Reads a request, or answers the status that refuses it.
pub fn read_request(
    socket: &TcpStream,
    within: Duration,
) -> io::Result<Result<Request, &'static str>> {
    let end = Instant::now() + within;
    let mut lines = BufReader::new(Until { socket, end }.take(MAX_REQUEST));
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
    let target = target.unwrap_or_default().to_owned();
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
    Ok(Ok(Request {
        head_only,
        target,
        range,
        chunked_ok,
    }))
}

/// Whether `value` is one plain byte range, the only kind that is passed on.
pub fn is_byte_range(value: &str) -> bool {
    let digits = |text: &str| text.len() < 20 && text.bytes().all(|b| b.is_ascii_digit());
    value
        .strip_prefix("bytes=")
        .and_then(|range| range.split_once('-'))
        .is_some_and(|(from, to)| digits(from) && digits(to) && !(from.is_empty() && to.is_empty()))
}

/// An answer with nothing in it: the client learns that it can't have this,
/// not what the server behind said.
pub fn refuse(mut connection: &TcpStream, status: &str) -> io::Result<()> {
    write!(
        connection,
        "HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    )
}

/// Says that there is nothing where a range starts, in something of `size`.
pub fn past_the_end(mut to: &TcpStream, size: Option<u64>) -> io::Result<()> {
    let size = size.map_or("*".to_owned(), |size| size.to_string());
    write!(
        to,
        "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{size}\r\n\
         Content-Length: 0\r\nConnection: close\r\n\r\n"
    )
}

/// Where the part that `range` asks for of `size` bytes starts and ends, all
/// of it for None. None when there is nothing there.
pub fn part_of(range: Option<&str>, size: u64) -> Option<(u64, u64)> {
    let whole = (0, size);
    let Some((from, to)) = range.and_then(|range| range.strip_prefix("bytes=")?.split_once('-'))
    else {
        return Some(whole);
    };
    let to = to.parse::<u64>().ok();
    let (from, end) = match from.parse::<u64>() {
        // One that ends before it starts asks for nothing in particular.
        Ok(from) if to.is_some_and(|to| to < from) => whole,
        Ok(from) => (from, to.map_or(size, |to| size.min(to.saturating_add(1)))),
        Err(_) => (size - to.unwrap_or(0).min(size), size),
    };
    (from < end).then_some((from, end))
}

/// Whether the player hung up. It sends nothing after its request, so there
/// is nothing to read until then.
pub fn has_gone(to: &TcpStream) -> bool {
    let _ = to.set_nonblocking(true);
    let gone = match to.peek(&mut [0]) {
        Ok(read) => read == 0,
        Err(error) => error.kind() != io::ErrorKind::WouldBlock,
    };
    let _ = to.set_nonblocking(false);
    gone
}

/// The bytes from a `Content-Range`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Part {
    pub from: u64,
    pub to: u64,
    pub of: Option<u64>,
}

impl Part {
    pub fn read(value: &str) -> Option<Self> {
        let (part, of) = value.trim().strip_prefix("bytes ")?.split_once('/')?;
        let (from, to) = part.split_once('-')?;
        let part = Part {
            from: from.parse().ok()?,
            to: to.parse().ok()?,
            of: match of {
                "*" => None,
                of => Some(of.parse().ok()?),
            },
        };
        let size = part.of.unwrap_or(u64::MAX);
        (part.from <= part.to && part.to < size).then_some(part)
    }

    /// Whether this is what `range` asks for. A server may give less of it,
    /// not something else.
    pub fn answers(&self, range: &str) -> bool {
        let Some((from, to)) = range.strip_prefix("bytes=").and_then(|r| r.split_once('-')) else {
            return false;
        };
        match (from.parse::<u64>(), to.parse::<u64>()) {
            (Ok(from), Ok(to)) => self.from == from && self.to <= to,
            (Ok(from), Err(_)) => self.from == from,
            // The last so many bytes.
            (Err(_), _) => self.of.is_none_or(|of| self.to + 1 == of),
        }
    }
}

/// Whether a body is HTML, XML, JSON or a playlist, whatever its type says.
/// No music or picture begins like one.
pub fn is_document(start: &[u8]) -> bool {
    let text = text_of(start);
    matches!(text.first(), Some(b'<' | b'{' | b'[')) || text.starts_with(b"#EXT")
}

/// `bytes` from the first one that isn't a byte order mark or white space.
pub fn text_of(bytes: &[u8]) -> &[u8] {
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    bytes.trim_ascii_start()
}
