//! A WebDAV server for Dart: `RustWebDavClient`
//! (lib/core/sources/webdav/webdav_client.dart) asks it what is in a folder
//! (see `crate::webdav`).

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, OnceLock};

use flutter_rust_bridge::frb;

use crate::frb_generated::StreamSink;
use crate::scan::documents::{is_audio_mime_type, is_supported};
use crate::webdav::certificate::Certificate;
use crate::webdav::client::{Account, Client, Login, Problem};
use crate::webdav::folders::is_system;
use crate::webdav::multistatus::Listing;
use crate::webdav::path::DavPath;

/// Where a server is and how to sign in to it.
pub struct WebdavAccount {
    /// Scheme, host, port and path, without a slash at the end.
    pub address: String,
    /// Empty for a server that asks nobody who they are.
    pub username: String,
    pub password: String,
    /// Whether the user accepted that the password crosses the network as it
    /// is, for an `http` address.
    pub allow_cleartext: bool,
    /// The SHA-256 of the certificate the user chose to trust, in lowercase
    /// hex. No other is then accepted.
    pub pinned_certificate: Option<String>,
}

/// Why a server gave no answer (see `webdav::client::Problem`).
pub enum WebdavProblem {
    BadAddress,
    Unreachable,
    TimedOut,
    Insecure,
    CertificateChanged,
    Cleartext,
    LoginNeeded,
    LoginRefused,
    LoginUnsupported,
    Forbidden,
    Missing,
    NotWebdav,
    Redirected,
    ServerError,
    BadAnswer,
    /// The Rust core broke on this question, not the server or the network.
    Internal,
}

/// The certificate a connection was refused for, for the user to compare
/// with what their server shows. Its names are its own words.
pub struct WebdavCertificate {
    /// SHA-256 of the certificate, in lowercase hex.
    pub sha256: String,
    pub subject: Option<String>,
    pub issuer: Option<String>,
    /// Seconds since 1970.
    pub not_before: Option<i64>,
    pub not_after: Option<i64>,
}

pub struct WebdavFolder {
    /// Below the server's address, as `open_folder` takes it.
    pub path: String,
    /// What a person calls it.
    pub name: String,
}

/// What is in a folder, or why that can't be said: `problem`.
pub struct WebdavAnswer {
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    /// For [WebdavProblem::Insecure] and [WebdavProblem::CertificateChanged].
    pub certificate: Option<WebdavCertificate>,
    /// The folder's whole path as a person reads it, empty for the server's
    /// address itself.
    pub label: String,
    /// By name, without the ones a server keeps for itself.
    pub folders: Vec<WebdavFolder>,
    /// How many audio files are directly in it.
    pub audio_files: u32,
}

/// A server, with the connections it keeps open between questions.
#[frb(opaque)]
pub struct WebdavServer(Arc<Server>);

struct Server {
    account: Account,
    /// Made by the first question, on its thread: the system's trusted
    /// certificates are read then.
    client: OnceLock<Result<Client, Problem>>,
}

impl Server {
    fn client(&self) -> Result<&Client, Problem> {
        self.client
            .get_or_init(|| Client::new(self.account.clone()))
            .as_ref()
            .map_err(Clone::clone)
    }
}

impl WebdavServer {
    #[frb(sync)]
    pub fn new(account: WebdavAccount) -> Self {
        let login = (!account.username.is_empty()).then(|| Login {
            username: account.username,
            password: account.password,
        });
        WebdavServer(Arc::new(Server {
            account: Account {
                address: account.address,
                login,
                allow_cleartext: account.allow_cleartext,
                pinned_certificate: account.pinned_certificate,
            },
            client: OnceLock::new(),
        }))
    }

    /// Sends what is in `folder` into `sink`, then closes it. `folder` is a
    /// path a listing gave, or empty for the server's address itself.
    ///
    /// On a thread of its own, as `http_fetch` is: a NAS that has to wake its
    /// disks holds that thread and none the bridge's other calls need. If no
    /// thread can be had the stream closes with no answer, which Dart reads
    /// as the core breaking.
    pub fn open_folder(&self, folder: String, sink: StreamSink<WebdavAnswer>) {
        self.ask(folder, sink, |client, folder| {
            client
                .list(folder)
                .map(|listing| contents(&listing, folder))
        });
    }

    /// Like `open_folder` without what is in it: whether the folder is still
    /// there and may still be seen.
    pub fn check_folder(&self, folder: String, sink: StreamSink<WebdavAnswer>) {
        self.ask(folder, sink, |client, folder| {
            client.check(folder).map(|()| WebdavAnswer::empty())
        });
    }

    fn ask(
        &self,
        folder: String,
        sink: StreamSink<WebdavAnswer>,
        question: impl FnOnce(&Client, &DavPath) -> Result<WebdavAnswer, Problem> + Send + 'static,
    ) {
        let server = Arc::clone(&self.0);
        let run = move || {
            let answer = guarded(|| {
                let folder = DavPath::parse(&folder).ok_or(Problem::Missing)?;
                question(server.client()?, &folder)
            });
            let _ = sink.add(answer);
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav".to_owned())
            .spawn(run);
    }
}

/// The answer `question` gives, a refusal or a panic in it included.
fn guarded(question: impl FnOnce() -> Result<WebdavAnswer, Problem>) -> WebdavAnswer {
    match catch_unwind(AssertUnwindSafe(question)) {
        Ok(Ok(answer)) => answer,
        Ok(Err(problem)) => WebdavAnswer::refused(problem),
        Err(_) => WebdavAnswer {
            problem: Some(WebdavProblem::Internal),
            ..WebdavAnswer::empty()
        },
    }
}

fn contents(listing: &Listing, folder: &DavPath) -> WebdavAnswer {
    let (folders, files): (Vec<_>, Vec<_>) = listing.children.iter().partition(|r| r.is_folder);
    let mut folders: Vec<WebdavFolder> = folders
        .iter()
        .map(|r| WebdavFolder {
            path: folder.join(&r.path).as_str().to_owned(),
            name: r.path.name(),
        })
        .filter(|f| !is_system(&f.name))
        .collect();
    folders.sort_by_cached_key(|f| f.name.to_lowercase());
    let audio = files
        .iter()
        .filter(|r| is_supported(&r.path.name()) || is_audio_mime_type(r.content_type.as_deref()))
        .count();
    WebdavAnswer {
        label: folder.label(),
        folders,
        audio_files: u32::try_from(audio).unwrap_or(u32::MAX),
        ..WebdavAnswer::empty()
    }
}

impl WebdavAnswer {
    fn empty() -> Self {
        WebdavAnswer {
            problem: None,
            status: None,
            certificate: None,
            label: String::new(),
            folders: Vec::new(),
            audio_files: 0,
        }
    }

    fn refused(problem: Problem) -> Self {
        let mut status = None;
        let mut shown = None;
        let problem = match problem {
            Problem::BadAddress => WebdavProblem::BadAddress,
            Problem::Unreachable => WebdavProblem::Unreachable,
            Problem::TimedOut => WebdavProblem::TimedOut,
            Problem::Insecure(certificate) => {
                shown = certificate;
                WebdavProblem::Insecure
            }
            Problem::CertificateChanged(certificate) => {
                shown = certificate;
                WebdavProblem::CertificateChanged
            }
            Problem::Cleartext => WebdavProblem::Cleartext,
            Problem::LoginNeeded => WebdavProblem::LoginNeeded,
            Problem::LoginRefused => WebdavProblem::LoginRefused,
            Problem::LoginUnsupported => WebdavProblem::LoginUnsupported,
            Problem::Forbidden => WebdavProblem::Forbidden,
            Problem::Missing => WebdavProblem::Missing,
            Problem::NotWebdav => WebdavProblem::NotWebdav,
            Problem::Redirected => WebdavProblem::Redirected,
            Problem::ServerError(code) => {
                status = Some(code);
                WebdavProblem::ServerError
            }
            Problem::BadAnswer => WebdavProblem::BadAnswer,
        };
        WebdavAnswer {
            problem: Some(problem),
            status,
            certificate: shown.map(certificate),
            ..WebdavAnswer::empty()
        }
    }
}

fn certificate(shown: Certificate) -> WebdavCertificate {
    WebdavCertificate {
        sha256: shown.sha256,
        subject: shown.subject,
        issuer: shown.issuer,
        not_before: shown.not_before,
        not_after: shown.not_after,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::webdav::multistatus::Resource;

    fn resource(name: &str, is_folder: bool, content_type: Option<&str>) -> Resource {
        Resource {
            path: DavPath::parse(name).expect("a name"),
            is_folder,
            content_type: content_type.map(str::to_owned),
            ..Resource::default()
        }
    }

    #[test]
    fn a_folder_shows_what_a_person_would_look_for() {
        let listing = Listing {
            is_folder: true,
            unreadable: 0,
            children: vec![
                resource("b%20side", true, None),
                resource("%40eaDir", true, None),
                resource("A", true, None),
                resource("Song.FLAC", false, Some("application/octet-stream")),
                resource("untitled", false, Some("audio/mpeg")),
                resource("cover.jpg", false, Some("image/jpeg")),
                // A folder with a name like a song's.
                resource("live.mp3", true, None),
            ],
        };
        let answer = contents(&listing, &DavPath::parse("Music").expect("a path"));
        let shown: Vec<(&str, &str)> = answer
            .folders
            .iter()
            .map(|f| (f.name.as_str(), f.path.as_str()))
            .collect();
        assert_eq!(
            shown,
            [
                ("A", "Music/A"),
                ("b side", "Music/b%20side"),
                ("live.mp3", "Music/live.mp3")
            ]
        );
        assert_eq!(answer.audio_files, 2);
    }

    #[test]
    fn a_panic_is_told_apart_from_a_bad_server() {
        let answer = guarded(|| panic!("injected"));
        assert!(matches!(answer.problem, Some(WebdavProblem::Internal)));
        let answer = guarded(|| Err(Problem::ServerError(503)));
        assert_eq!(answer.status, Some(503));
    }
}
