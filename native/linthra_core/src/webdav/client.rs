//! Asks a WebDAV server what is in a folder, or for a file.
//!
//! Three rules keep the password where the user sent it. It goes over plain
//! `http` only when the user said so for this server, and then only once the
//! server asked for it. A redirect is followed only on the very address it
//! came from. And a failure says what kind it was, never the address, the
//! path or a header.

use std::fmt;
use std::io::{BufReader, Read};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use base64::prelude::{Engine, BASE64_STANDARD};
use ureq::http::{header, HeaderMap, HeaderName, Method, Request, Response, StatusCode, Uri};
use ureq::unversioned::resolver::DefaultResolver;
use ureq::unversioned::transport::{ConnectProxyConnector, Connector, TcpConnector};
use ureq::Body;

use super::certificate::Certificate;
use super::multistatus::{self, Listing, Resource, Unusable};
use super::path::DavPath;
use super::tls::{Judge, TlsConnector};
use crate::http::{self, Failure};
use crate::local_server::Part;
use crate::sync_pace::MOST_OUT;

/// How long an answer may take to begin. A NAS wakes its disks first, which
/// alone can take ten seconds or more.
const TIMEOUT: Duration = Duration::from_secs(40);

/// How long a listing may take in all. A folder with thousands of songs needs
/// minutes on a slow connection: one that keeps coming is waited for, and
/// asking for it again would only start over.
const LISTING_TIMEOUT: Duration = Duration::from_secs(600);

/// How long finding the server may take: one that is off must not look like
/// one that is slow.
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

/// How long a file or a listing may go quiet while it is being read.
const STALL_TIMEOUT: Duration = Duration::from_secs(30);

const MAX_REDIRECTS: usize = 3;

/// A server, as the user set it up.
#[derive(Clone)]
pub struct Account {
    /// Scheme, host, port and path, without a slash at the end.
    pub address: String,
    /// None for a server that asks nobody who they are.
    pub login: Option<Login>,
    /// Whether the user accepted that the password crosses the network as it
    /// is, for an `http` address.
    pub allow_cleartext: bool,
    /// The SHA-256 of the certificate the user chose to trust.
    pub pinned_certificate: Option<String>,
}

#[derive(Clone)]
pub struct Login {
    pub username: String,
    pub password: String,
}

impl fmt::Debug for Login {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Login(redacted)")
    }
}

impl Login {
    /// The `Authorization` header of HTTP Basic (RFC 7617).
    fn basic(&self) -> String {
        let pair = format!("{}:{}", self.username, self.password);
        format!("Basic {}", BASE64_STANDARD.encode(pair))
    }
}

/// Why a question got no answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Problem {
    /// The address isn't one, or has a name and password in it.
    BadAddress,
    Unreachable,
    TimedOut,
    /// The platform doesn't trust the certificate, or TLS failed some other
    /// way: then there is no certificate to show.
    Insecure(Option<Certificate>),
    /// It isn't the certificate the user trusts.
    CertificateChanged(Option<Certificate>),
    /// The server wants the password over plain `http`, which the user hasn't
    /// accepted.
    Cleartext,
    /// The server wants to know who is asking, and nobody was given.
    LoginNeeded,
    /// The name or the password is wrong.
    LoginRefused,
    /// The server only takes a kind of sign-in Linthra doesn't have (Digest).
    LoginUnsupported,
    /// The account may not see this folder.
    Forbidden,
    /// There is no such folder.
    Missing,
    /// Something answers, but not WebDAV.
    NotWebdav,
    /// The server sends its visitors to another address.
    Redirected,
    ServerError(u16),
    /// A listing that broke off or can't be read.
    BadAnswer,
}

/// A file, or part of one, on its way.
pub struct File {
    pub body: Box<dyn Read + Send>,
    /// Of the whole file.
    pub size: Option<u64>,
    pub etag: Option<String>,
    /// When it last changed, as the server writes it.
    pub modified: Option<String>,
    pub content_type: Option<String>,
    /// Whether the server sent the part it was asked for, and not all of it.
    pub is_part: bool,
}

/// Why there is no file to read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NoFile {
    /// It isn't that long: this is how long it is.
    PastTheEnd(Option<u64>),
    Problem(Problem),
}

impl From<Problem> for NoFile {
    fn from(problem: Problem) -> Self {
        NoFile::Problem(problem)
    }
}

/// How much to ask about a folder.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Depth {
    Itself,
    Children,
}

/// One server, with the connections it keeps open.
pub struct Client {
    account: Account,
    origin: Origin,
    /// The path of the address.
    base: DavPath,
    agent: ureq::Agent,
    judge: Arc<Judge>,
    /// Whether the server asked for the password. Before that it isn't sent
    /// over plain `http`.
    asked_for_login: AtomicBool,
    /// Whether the server says what the account may do with each file, which
    /// is how a Nextcloud or ownCloud is told from the others.
    tells_permissions: AtomicBool,
}

impl Client {
    pub fn new(account: Account) -> Result<Self, Problem> {
        let uri: Uri = account.address.parse().map_err(|_| Problem::BadAddress)?;
        let origin = Origin::of(&uri).ok_or(Problem::BadAddress)?;
        if uri.query().is_some() {
            return Err(Problem::BadAddress);
        }
        let base = DavPath::parse(uri.path()).ok_or(Problem::BadAddress)?;
        let judge = Judge::new(account.pinned_certificate.clone())
            .map(Arc::new)
            .map_err(|_| Problem::Insecure(None))?;
        let tls = TlsConnector::new(Arc::clone(&judge)).map_err(|_| Problem::Insecure(None))?;
        let config = ureq::Agent::config_builder()
            .http_status_as_error(false)
            .allow_non_standard_methods(true)
            // Followed here instead: see `ask`.
            .max_redirects(0)
            .max_redirects_will_error(false)
            .timeout_global(Some(LISTING_TIMEOUT))
            .timeout_connect(Some(CONNECT_TIMEOUT))
            .timeout_recv_response(Some(TIMEOUT))
            .timeout_per_read(Some(STALL_TIMEOUT))
            // As many as a scan has out at once: one more would open a
            // connection for each request.
            .max_idle_connections_per_host(MOST_OUT as usize)
            .build();
        let connector =
            ().chain(ConnectProxyConnector::default())
                .chain(TcpConnector::default())
                .chain(tls);
        Ok(Client {
            account,
            origin,
            base,
            agent: ureq::Agent::with_parts(config, connector, DefaultResolver::default()),
            judge,
            asked_for_login: AtomicBool::new(false),
            tells_permissions: AtomicBool::new(false),
        })
    }

    /// What is directly in `folder`, a path below the server's address.
    pub fn list(&self, folder: &DavPath) -> Result<Listing, Problem> {
        self.folder(folder, Depth::Children)
    }

    /// Whether `folder` is still there and the account may still see it.
    pub fn check(&self, folder: &DavPath) -> Result<(), Problem> {
        self.look_at(folder).map(|_| ())
    }

    /// What the server says about `folder` itself.
    pub fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem> {
        let itself = self.folder(folder, Depth::Itself)?.itself;
        let tells = itself.as_ref().is_some_and(|r| r.permissions.is_some());
        self.tells_permissions.store(tells, Ordering::Relaxed);
        Ok(itself)
    }

    fn folder(&self, folder: &DavPath, depth: Depth) -> Result<Listing, Problem> {
        let path = self.base.join(folder);
        // With the slash: without it many servers answer a redirect first.
        let slash = if path.is_root() { "" } else { "/" };
        let target = format!("/{}{slash}", path.as_str());
        let answer = self.ask(target, |target, login| self.propfind(target, depth, login))?;
        if answer.status() != StatusCode::MULTI_STATUS {
            return Err(self.problem_of(&answer));
        }
        let body = answer
            .into_body()
            .into_with_config()
            .limit(http::BODY_LIMIT)
            .reader();
        let listing = multistatus::read(BufReader::new(body), &path).map_err(|e| match e {
            Unusable::NotMultistatus => Problem::NotWebdav,
            Unusable::Malformed => Problem::BadAnswer,
            Unusable::Io(error) => self.failed(&ureq::Error::from(error)),
        })?;
        if listing.is_folder {
            Ok(listing)
        } else {
            Err(Problem::Missing)
        }
    }

    /// The file at `path` from the byte `from`, up to and with the byte `to`.
    /// A server that doesn't send parts of files is read past what is before.
    pub fn read_file(&self, path: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile> {
        let target = format!("/{}", self.base.join(path).as_str());
        let to = to.map_or(String::new(), |to| to.to_string());
        let range = format!("bytes={from}-{to}");
        let mut answer = self.ask(target.clone(), |target, login| {
            self.get(target, Some(&range), login)
        })?;
        let mut part = part_of(&answer);
        if answer.status() == StatusCode::PARTIAL_CONTENT
            && !part.is_some_and(|p| p.answers(&range))
        {
            // It says it sends something else than it was asked for.
            answer = self.ask(target, |target, login| self.get(target, None, login))?;
            part = None;
        }
        let size = match answer.status() {
            StatusCode::PARTIAL_CONTENT => part.and_then(|part| part.of),
            StatusCode::OK => given(&answer, header::CONTENT_LENGTH).and_then(|n| n.parse().ok()),
            StatusCode::RANGE_NOT_SATISFIABLE => {
                let size = given(&answer, header::CONTENT_RANGE)
                    .and_then(|range| range.strip_prefix("bytes */")?.parse().ok());
                return Err(NoFile::PastTheEnd(size));
            }
            _ => return Err(self.problem_of(&answer).into()),
        };
        let content_type = given(&answer, header::CONTENT_TYPE).map(str::to_owned);
        if content_type.as_deref().is_some_and(is_web_page) {
            return Err(Problem::NotWebdav.into());
        }
        if given(&answer, header::CONTENT_ENCODING).is_some_and(|coding| coding != "identity") {
            return Err(Problem::BadAnswer.into());
        }
        let is_part = part.is_some();
        let skip = if is_part { 0 } else { from };
        if size.is_some_and(|size| skip > 0 && skip >= size) {
            return Err(NoFile::PastTheEnd(size));
        }
        let etag = given(&answer, header::ETAG).map(str::to_owned);
        let modified = given(&answer, header::LAST_MODIFIED).map(str::to_owned);
        let mut body = answer
            .into_body()
            .into_with_config()
            .limit(u64::MAX)
            .reader();
        let skipped = std::io::copy(&mut body.by_ref().take(skip), &mut std::io::sink())
            .map_err(|error| self.failed(&ureq::Error::from(error)))?;
        if skipped < skip {
            return Err(Problem::Unreachable.into());
        }
        Ok(File {
            body: Box::new(body),
            size,
            etag,
            modified,
            content_type,
            is_part,
        })
    }

    fn problem_of(&self, answer: &Response<Body>) -> Problem {
        let status = answer.status();
        match status {
            StatusCode::UNAUTHORIZED => self.refused(answer.headers()),
            StatusCode::FORBIDDEN => Problem::Forbidden,
            StatusCode::NOT_FOUND | StatusCode::GONE => Problem::Missing,
            StatusCode::NOT_IMPLEMENTED => Problem::NotWebdav,
            StatusCode::TOO_MANY_REQUESTS | StatusCode::LOCKED => {
                Problem::ServerError(status.as_u16())
            }
            _ if status.is_redirection() => Problem::Redirected,
            _ if status.is_server_error() => Problem::ServerError(status.as_u16()),
            _ => Problem::NotWebdav,
        }
    }

    /// Asks for `target`, again with the password if the server asks for it,
    /// and again where it redirects to on the same address.
    fn ask(
        &self,
        mut target: String,
        send: impl Fn(&str, Option<&Login>) -> Result<Response<Body>, Problem>,
    ) -> Result<Response<Body>, Problem> {
        let mut redirects = 0;
        loop {
            let login = self.login_to_send();
            let answer = send(&target, login)?;
            let status = answer.status();
            if status == StatusCode::UNAUTHORIZED && login.is_none() {
                if self.account.login.is_none() || !offers_basic(answer.headers()) {
                    return Ok(answer);
                }
                if !self.origin.secure && !self.account.allow_cleartext {
                    return Err(Problem::Cleartext);
                }
                self.asked_for_login.store(true, Ordering::Relaxed);
                continue;
            }
            if !matches!(status.as_u16(), 301 | 302 | 307 | 308) || redirects == MAX_REDIRECTS {
                return Ok(answer);
            }
            let next = answer
                .headers()
                .get(header::LOCATION)
                .and_then(|location| location.to_str().ok())
                .and_then(|location| self.origin.path_on_it(location));
            target = next.ok_or(Problem::Redirected)?;
            redirects += 1;
        }
    }

    fn login_to_send(&self) -> Option<&Login> {
        let login = self.account.login.as_ref()?;
        let asked = self.asked_for_login.load(Ordering::Relaxed);
        (self.origin.secure || asked).then_some(login)
    }

    fn propfind(
        &self,
        target: &str,
        depth: Depth,
        login: Option<&Login>,
    ) -> Result<Response<Body>, Problem> {
        let mut request = Request::builder()
            .method(Method::from_bytes(b"PROPFIND").map_err(|_| Problem::BadAddress)?)
            .uri(format!("{}{target}", self.origin.text))
            .header("depth", if depth == Depth::Itself { "0" } else { "1" })
            .header(header::CONTENT_TYPE, "application/xml; charset=utf-8");
        if let Some(login) = login {
            request = request.header(header::AUTHORIZATION, login.basic());
        }
        let wants = if depth == Depth::Itself || self.tells_permissions.load(Ordering::Relaxed) {
            multistatus::REQUEST_WITH_PERMISSIONS
        } else {
            multistatus::REQUEST
        };
        let request = request.body(wants).map_err(|_| Problem::BadAddress)?;
        self.send(request)
    }

    /// Asks for a file, or for `range` of it. How long it may take is up to
    /// whoever listens: only a server that goes quiet is given up on.
    fn get(
        &self,
        target: &str,
        range: Option<&str>,
        login: Option<&Login>,
    ) -> Result<Response<Body>, Problem> {
        let mut request = Request::builder()
            .method(Method::GET)
            .uri(format!("{}{target}", self.origin.text))
            .header(header::ACCEPT_ENCODING, "identity");
        if let Some(range) = range {
            request = request.header(header::RANGE, range);
        }
        if let Some(login) = login {
            request = request.header(header::AUTHORIZATION, login.basic());
        }
        let request = request.body(()).map_err(|_| Problem::BadAddress)?;
        let request = self
            .agent
            .configure_request(request)
            .timeout_global(None)
            .build();
        self.send(request)
    }

    fn send(&self, request: Request<impl ureq::AsSendBody>) -> Result<Response<Body>, Problem> {
        // Of an earlier connection: it says nothing about this one.
        self.judge.take_refused();
        self.agent.run(request).map_err(|e| self.failed(&e))
    }

    fn failed(&self, error: &ureq::Error) -> Problem {
        match http::failure(error) {
            Failure::Unreachable => Problem::Unreachable,
            Failure::TimedOut => Problem::TimedOut,
            Failure::Insecure if self.judge.is_pinned() => match self.judge.take_refused() {
                Some(other) => Problem::CertificateChanged(Some(other)),
                None => Problem::Insecure(None),
            },
            Failure::Insecure => Problem::Insecure(self.judge.take_refused()),
            Failure::BadRequest => Problem::BadAddress,
            Failure::BadResponse => Problem::BadAnswer,
        }
    }

    fn refused(&self, headers: &HeaderMap) -> Problem {
        if self.account.login.is_none() {
            Problem::LoginNeeded
        } else if offers_basic(headers) || !headers.contains_key(header::WWW_AUTHENTICATE) {
            Problem::LoginRefused
        } else {
            Problem::LoginUnsupported
        }
    }
}

fn given(answer: &Response<Body>, name: HeaderName) -> Option<&str> {
    answer.headers().get(name)?.to_str().ok()
}

fn part_of(answer: &Response<Body>) -> Option<Part> {
    given(answer, header::CONTENT_RANGE).and_then(Part::read)
}

/// Whether this is the type of a sign-in or error page.
fn is_web_page(content_type: &str) -> bool {
    let essence = content_type.split(';').next().unwrap_or_default().trim();
    essence.eq_ignore_ascii_case("text/html")
        || essence.eq_ignore_ascii_case("application/xhtml+xml")
}

/// Whether a 401 lets the client sign in with HTTP Basic. One header can hold
/// several offers, and there can be several headers.
fn offers_basic(headers: &HeaderMap) -> bool {
    headers
        .get_all(header::WWW_AUTHENTICATE)
        .iter()
        .filter_map(|value| value.to_str().ok())
        .flat_map(|value| value.split(','))
        .any(|part| {
            let scheme = part.split_ascii_whitespace().next().unwrap_or_default();
            scheme.eq_ignore_ascii_case("basic")
        })
}

/// Where a server is: the only place its password goes.
struct Origin {
    secure: bool,
    host: String,
    port: u16,
    /// As a URL starts with it.
    text: String,
}

impl Origin {
    /// None for an address that isn't http(s), or that carries a password:
    /// one in an address ends up in logs and lists.
    fn of(uri: &Uri) -> Option<Self> {
        let secure = match uri.scheme_str()? {
            "https" => true,
            "http" => false,
            _ => return None,
        };
        let authority = uri.authority()?;
        if authority.as_str().contains('@') || authority.host().is_empty() {
            return None;
        }
        Some(Origin {
            secure,
            host: authority.host().to_ascii_lowercase(),
            port: authority
                .port_u16()
                .unwrap_or(if secure { 443 } else { 80 }),
            text: format!("{}://{authority}", uri.scheme_str()?),
        })
    }

    fn is_same(&self, other: &Origin) -> bool {
        (self.secure, &self.host, self.port) == (other.secure, &other.host, other.port)
    }

    /// The path a redirect points to, when it stays on this address.
    fn path_on_it(&self, location: &str) -> Option<String> {
        // `//host/path` is another host.
        if location.starts_with('/') && !location.starts_with("//") {
            let path: Uri = location.parse().ok()?;
            return Some(path.path_and_query()?.to_string());
        }
        let uri: Uri = location.parse().ok()?;
        let there = Origin::of(&uri)?;
        self.is_same(&there)
            .then(|| uri.path_and_query().map(ToString::to_string))
            .flatten()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_redirect_stays_on_scheme_host_and_port() {
        let origin = |address: &str| Origin::of(&address.parse().unwrap()).unwrap();
        let nas = origin("https://NAS.example/dav");
        for there in [
            "/new/",
            "https://nas.example/new/",
            "https://nas.example:443/new/",
        ] {
            assert_eq!(nas.path_on_it(there).as_deref(), Some("/new/"), "{there}");
        }
        for elsewhere in [
            "http://nas.example/new/",
            "http://nas.example:443/new/",
            "https://nas.example:5006/new/",
            "https://nas.example.evil.example/new/",
            "https://alice@nas.example/new/",
            "//evil.example/new/",
            "new/",
        ] {
            assert_eq!(nas.path_on_it(elsewhere), None, "{elsewhere}");
        }
        assert!(origin("http://nas.example").is_same(&origin("http://nas.example:80")));
    }
}
