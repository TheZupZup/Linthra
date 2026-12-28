//! The Linthra agent: what stands between a Cast receiver and everything
//! else. It holds the one connection to the receiver ([Session]) and serves
//! it what it plays ([Relay]), so a server's address and login go in here and
//! stay here.
//!
//! One thread owns the session. Another only reads the socket and hands over
//! what arrives, so nothing has to wake up to look.

use std::fmt;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, Shutdown, SocketAddr, SocketAddrV4, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, ClientConnection, DigitallySignedStruct, SignatureScheme};

use super::certificate::Certificate;
use super::device_auth::{self, Roots};
use super::relay::{Kind, Relay};
use super::session::{self, Command, End, Event, Item, Session};
use crate::http;

const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const WRITE_TIMEOUT: Duration = Duration::from_secs(10);
/// How long the connection may take to become a private one.
const TLS_TIMEOUT: Duration = Duration::from_secs(10);

/// What to play, at its real address.
#[derive(Clone, Default, PartialEq)]
pub struct Track {
    pub id: u64,
    pub url: String,
    pub content_type: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub duration: Option<u64>,
    pub artwork: Option<String>,
    pub position: u64,
    pub paused: bool,
}

/// Without the address: it holds a login, and this ends up in a message
/// sooner or later.
impl fmt::Debug for Track {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "Track({}, from {})", self.id, self.position)
    }
}

enum Order {
    Play(Box<Track>),
    Tell(Command),
    Bytes(Vec<u8>),
    Hangup,
}

/// Why a session couldn't be opened, or how it ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Over {
    /// Nothing answers at that address.
    Unreachable,
    /// The address isn't one of a device on this network.
    NotLocal,
    /// The relay couldn't listen.
    NoRelay,
    Session(End),
}

#[derive(Debug, Clone, PartialEq)]
pub enum Report {
    Event(Event),
    Over(Over),
}

pub struct Agent {
    orders: Sender<Order>,
    left: Arc<AtomicBool>,
}

impl Agent {
    /// Opens a session with the receiver at `address`. `known` is the
    /// fingerprint it had before. Whatever happens is told to `report`, the
    /// last thing always being an [Report::Over]. An error when there can be
    /// no thread to do it on.
    pub fn open(
        address: SocketAddrV4,
        known: Option<String>,
        report: impl FnMut(Report) + Send + 'static,
    ) -> io::Result<Self> {
        Self::open_with(&device_auth::GOOGLE, false, address, known, report)
    }

    /// Like [Agent::open], with a receiver on this very device and roots of
    /// its own.
    #[cfg(test)]
    pub fn open_here(
        roots: &'static Roots<'static>,
        address: SocketAddrV4,
        known: Option<String>,
        report: impl FnMut(Report) + Send + 'static,
    ) -> io::Result<Self> {
        Self::open_with(roots, true, address, known, report)
    }

    fn open_with(
        roots: &'static Roots<'static>,
        loopback: bool,
        address: SocketAddrV4,
        known: Option<String>,
        report: impl FnMut(Report) + Send + 'static,
    ) -> io::Result<Self> {
        let (orders, inbox) = mpsc::channel();
        let left = Arc::new(AtomicBool::new(false));
        let agent = Agent {
            orders: orders.clone(),
            left: Arc::clone(&left),
        };
        let run = move || {
            let report = Arc::new(Mutex::new(report));
            let tell = |r| (report.lock().unwrap_or_else(|e| e.into_inner()))(r);
            let run = std::panic::AssertUnwindSafe(|| {
                run(
                    roots, loopback, address, known, orders, &inbox, &left, &tell,
                )
            });
            // A panic is a bug here, and still has to end the session.
            let over = std::panic::catch_unwind(run)
                .unwrap_or(Err(Over::Session(End::Lost)))
                .map_or_else(|over| over, Over::Session);
            tell(Report::Over(over));
        };
        std::thread::Builder::new()
            .name("linthra-cast".into())
            .spawn(run)?;
        Ok(agent)
    }

    pub fn play(&self, track: Track) {
        let _ = self.orders.send(Order::Play(Box::new(track)));
    }

    pub fn tell(&self, command: Command) {
        if command == Command::Leave {
            // Seen even while connecting, when nobody reads orders yet.
            self.left.store(true, Ordering::SeqCst);
        }
        let _ = self.orders.send(Order::Tell(command));
    }
}

impl Drop for Agent {
    fn drop(&mut self) {
        self.tell(Command::Leave);
    }
}

#[allow(clippy::too_many_arguments)]
fn run(
    roots: &'static Roots<'static>,
    loopback: bool,
    address: SocketAddrV4,
    known: Option<String>,
    orders: Sender<Order>,
    inbox: &Receiver<Order>,
    left: &AtomicBool,
    tell: &dyn Fn(Report),
) -> Result<End, Over> {
    if !is_on_this_network(*address.ip()) && !loopback {
        return Err(Over::NotLocal);
    }
    let unreachable = |_: io::Error| Over::Unreachable;
    let socket =
        TcpStream::connect_timeout(&address.into(), CONNECT_TIMEOUT).map_err(unreachable)?;
    if left.load(Ordering::SeqCst) {
        return Ok(End::Left);
    }
    socket.set_nodelay(true).map_err(unreachable)?;
    socket
        .set_write_timeout(Some(WRITE_TIMEOUT))
        .map_err(unreachable)?;
    let SocketAddr::V4(here) = socket.local_addr().map_err(unreachable)? else {
        return Err(Over::NotLocal);
    };
    if !is_on_this_network(*here.ip()) && !loopback {
        return Err(Over::NotLocal);
    }
    let reading = socket.try_clone().map_err(unreachable)?;
    // However this ends, the reading thread has to end with it.
    let _hangup = HangUp(&socket);
    std::thread::Builder::new()
        .name("linthra-cast-read".into())
        .spawn(move || read(reading, &orders))
        .map_err(unreachable)?;

    // Listening before the receiver is told anything: without a relay there
    // is nothing to offer it.
    let relay = Relay::start(*here.ip(), *address.ip()).map_err(|_| Over::NoRelay)?;
    let mut line = Line {
        tls: ClientConnection::new(
            Arc::new(tls_config()),
            ServerName::IpAddress(std::net::IpAddr::V4(*address.ip()).into()),
        )
        .map_err(|_| Over::Unreachable)?,
        socket: &socket,
    };
    let peer = line.shake_hands(inbox, left)?;
    let Some(peer) = peer else {
        return Ok(End::Left);
    };

    let started = Instant::now();
    let now = || started.elapsed().as_millis() as session::Millis;
    let nonce = device_auth::nonce().ok_or(Over::Unreachable)?;
    let mut session = Session::new(roots, peer, nonce, known, now());
    // What came right behind the handshake.
    match line.take_plain() {
        Ok(bytes) if !bytes.is_empty() => session.received(&bytes, now()),
        Ok(_) => {}
        Err(_) => session.disconnected(),
    }
    loop {
        if line.write(&session.take_output()).is_err() {
            session.disconnected();
        }
        while let Some(event) = session.next_event() {
            match event {
                Event::Ended(end) => return Ok(end),
                Event::Accepted(item) => relay.keep_only(item),
                Event::Rejected(item) => relay.withdraw(item),
                _ => {}
            }
            tell(Report::Event(event));
        }
        let wait = session.deadline().saturating_sub(now());
        let order = match inbox.recv_timeout(Duration::from_millis(wait.min(60_000))) {
            Ok(order) => Some(order),
            Err(RecvTimeoutError::Timeout) => None,
            Err(RecvTimeoutError::Disconnected) => Some(Order::Hangup),
        };
        match order {
            None => session.tick(now()),
            Some(Order::Bytes(bytes)) => match line.read(&bytes) {
                Ok(plain) => session.received(&plain, now()),
                Err(_) => session.disconnected(),
            },
            Some(Order::Hangup) => session.disconnected(),
            Some(Order::Tell(command)) => session.command(command, now()),
            Some(Order::Play(track)) => {
                let id = track.id;
                match relayed(&relay, *track) {
                    Some(item) => session.command(Command::Load(item), now()),
                    None => tell(Report::Event(Event::Rejected(id))),
                }
            }
        }
        if now() >= session.deadline() {
            session.tick(now());
        }
    }
}

/// `track` as the receiver gets to see it: every address is the relay's.
fn relayed(relay: &Relay, track: Track) -> Option<Item> {
    let content_type = track.content_type;
    let url = relay.publish(track.id, Kind::Audio, track.url, content_type.clone())?;
    let artwork = track
        .artwork
        .and_then(|cover| relay.publish(track.id, Kind::Cover, cover, "image/jpeg".into()));
    Some(Item {
        id: track.id,
        url,
        content_type,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.duration,
        artwork,
        position: track.position,
        paused: track.paused,
    })
}

/// Whether an address belongs to a home network.
fn is_on_this_network(address: Ipv4Addr) -> bool {
    address.is_private() || address.is_link_local()
}

struct HangUp<'a>(&'a TcpStream);

impl Drop for HangUp<'_> {
    fn drop(&mut self) {
        let _ = self.0.shutdown(Shutdown::Both);
    }
}

fn read(mut socket: TcpStream, orders: &Sender<Order>) {
    let mut buffer = vec![0; 16 * 1024];
    loop {
        let order = match socket.read(&mut buffer) {
            Ok(0) => Order::Hangup,
            Ok(read) => Order::Bytes(buffer[..read].to_vec()),
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => Order::Hangup,
        };
        let over = matches!(order, Order::Hangup);
        if orders.send(order).is_err() || over {
            return;
        }
    }
}

/// The connection's TLS side.
struct Line<'a> {
    tls: ClientConnection,
    socket: &'a TcpStream,
}

impl Line<'_> {
    /// Answers the receiver's certificate, or None when leaving came first.
    fn shake_hands(
        &mut self,
        inbox: &Receiver<Order>,
        left: &AtomicBool,
    ) -> Result<Option<Vec<u8>>, Over> {
        let until = Instant::now() + TLS_TIMEOUT;
        self.flush().map_err(|_| Over::Unreachable)?;
        while self.tls.is_handshaking() {
            let wait = until.saturating_duration_since(Instant::now());
            match inbox.recv_timeout(wait) {
                Ok(Order::Bytes(bytes)) => {
                    self.feed(&bytes).map_err(|_| Over::Unreachable)?;
                }
                Ok(Order::Hangup) | Err(_) => return Err(Over::Unreachable),
                // Nothing to play or tell yet, except to leave.
                Ok(_) => {}
            }
            if left.load(Ordering::SeqCst) {
                return Ok(None);
            }
        }
        let certificates = self.tls.peer_certificates().unwrap_or_default();
        let peer = certificates.first().ok_or(Over::Unreachable)?;
        Ok(Some(peer.to_vec()))
    }

    fn feed(&mut self, mut bytes: &[u8]) -> io::Result<()> {
        while !bytes.is_empty() {
            self.tls.read_tls(&mut bytes)?;
            let state = self.tls.process_new_packets();
            // Also when it failed: that is how the other side learns why.
            self.flush()?;
            state.map_err(io::Error::other)?;
        }
        Ok(())
    }

    fn read(&mut self, mut bytes: &[u8]) -> io::Result<Vec<u8>> {
        let mut plain = Vec::new();
        while !bytes.is_empty() {
            self.tls.read_tls(&mut bytes)?;
            let state = self.tls.process_new_packets();
            self.flush()?;
            state.map_err(io::Error::other)?;
            plain.append(&mut self.take_plain()?);
        }
        Ok(plain)
    }

    /// What was decrypted and not read yet.
    fn take_plain(&mut self) -> io::Result<Vec<u8>> {
        let mut plain = Vec::new();
        match self.tls.reader().read_to_end(&mut plain) {
            Ok(_) => Ok(plain),
            // Nothing more for now.
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => Ok(plain),
            Err(e) => Err(e),
        }
    }

    fn write(&mut self, plain: &[u8]) -> io::Result<()> {
        self.tls.writer().write_all(plain)?;
        self.flush()
    }

    fn flush(&mut self) -> io::Result<()> {
        while self.tls.wants_write() {
            self.tls.write_tls(&mut self.socket)?;
        }
        Ok(())
    }
}

fn tls_config() -> ClientConfig {
    ClientConfig::builder_with_provider(http::crypto())
        .with_safe_default_protocol_versions()
        .expect("ring supports TLS 1.2 and 1.3")
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(AnyCertificate))
        .with_no_client_auth()
}

/// Lets a receiver through with any certificate, because all of them make
/// their own. Who it really is gets settled right after, by [device_auth],
/// which has it vouch for this very certificate. What is checked here is that
/// it holds the certificate's key, without which that would prove nothing.
#[derive(Debug)]
struct AnyCertificate;

impl ServerCertVerifier for AnyCertificate {
    fn verify_server_cert(
        &self,
        _: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signed: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        holds_the_key(message, certificate, signed)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signed: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        holds_the_key(message, certificate, signed)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![
            SignatureScheme::RSA_PSS_SHA256,
            SignatureScheme::RSA_PSS_SHA384,
            SignatureScheme::RSA_PSS_SHA512,
            SignatureScheme::RSA_PKCS1_SHA256,
            SignatureScheme::RSA_PKCS1_SHA384,
            SignatureScheme::RSA_PKCS1_SHA512,
            SignatureScheme::ECDSA_NISTP256_SHA256,
            SignatureScheme::ECDSA_NISTP384_SHA384,
        ]
    }
}

fn holds_the_key(
    message: &[u8],
    certificate: &CertificateDer<'_>,
    signed: &DigitallySignedStruct,
) -> Result<HandshakeSignatureValid, rustls::Error> {
    use ring::signature as s;
    let algorithm: &'static dyn s::VerificationAlgorithm = match signed.scheme {
        SignatureScheme::RSA_PSS_SHA256 => &s::RSA_PSS_2048_8192_SHA256,
        SignatureScheme::RSA_PSS_SHA384 => &s::RSA_PSS_2048_8192_SHA384,
        SignatureScheme::RSA_PSS_SHA512 => &s::RSA_PSS_2048_8192_SHA512,
        SignatureScheme::RSA_PKCS1_SHA256 => &s::RSA_PKCS1_2048_8192_SHA256,
        SignatureScheme::RSA_PKCS1_SHA384 => &s::RSA_PKCS1_2048_8192_SHA384,
        SignatureScheme::RSA_PKCS1_SHA512 => &s::RSA_PKCS1_2048_8192_SHA512,
        SignatureScheme::ECDSA_NISTP256_SHA256 => &s::ECDSA_P256_SHA256_ASN1,
        SignatureScheme::ECDSA_NISTP384_SHA384 => &s::ECDSA_P384_SHA384_ASN1,
        _ => return Err(rustls::Error::General("signature scheme".into())),
    };
    let bad = |_| rustls::Error::InvalidCertificate(rustls::CertificateError::BadEncoding);
    let certificate = Certificate::parse(certificate).map_err(bad)?;
    s::UnparsedPublicKey::new(algorithm, certificate.public_key)
        .verify(message, signed.signature())
        .map(|_| HandshakeSignatureValid::assertion())
        .map_err(|_| rustls::Error::InvalidCertificate(rustls::CertificateError::BadSignature))
}
