//! A server and a scan as the app holds them: made at once, and connected or
//! opened by the first question, on the thread that asks it.

use std::path::Path;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use super::client::{Account, Client, File, NoFile, Problem};
use super::covers::{self, Covers};
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::scan::{Batch, Control, Folders, Halt, Pace, Scan};
use super::stream::{Hint, Streams};
use super::tag_reader::Files;
use crate::local_server::lock;

pub struct Server {
    account: Account,
    /// The system's trusted certificates are read when it is made.
    client: OnceLock<Result<Arc<Client>, Problem>>,
    serving: Mutex<Serving>,
    /// Whether a song that plays needs all of the connection.
    is_behind: Arc<AtomicBool>,
}

/// What this device serves of it, to the player and to the app.
#[derive(Default)]
struct Serving {
    streams: Option<Arc<Streams>>,
    /// Apart from the player's, so that a hundred songs being kept don't take
    /// the address of the one that plays.
    downloads: Option<Arc<Streams>>,
    covers: Option<Covers>,
    /// Whether the player waits for sound.
    waits: bool,
    closed: bool,
}

impl Server {
    pub fn new(account: Account) -> Self {
        Server {
            account,
            client: OnceLock::new(),
            serving: Mutex::default(),
            is_behind: Arc::default(),
        }
    }

    pub fn account(&self) -> &Account {
        &self.account
    }

    pub fn client(&self) -> Result<&Arc<Client>, Problem> {
        self.client
            .get_or_init(|| Client::new(self.account.clone()).map(Arc::new))
            .as_ref()
            .map_err(Clone::clone)
    }

    /// An address on this device where the player finds the song at `path`, or
    /// with `to_keep` whoever saves it. None once closed, or when this device
    /// lets nobody listen.
    pub fn open_song(
        &self,
        path: &DavPath,
        to_keep: bool,
        hint: &Hint,
    ) -> Result<Option<String>, Problem> {
        let client = self.client()?;
        let streams = {
            let mut serving = lock(&self.serving);
            if serving.closed {
                return Ok(None);
            }
            let waits = serving.waits && !to_keep;
            let streams = if to_keep {
                &mut serving.downloads
            } else {
                &mut serving.streams
            };
            match streams {
                Some(streams) => Arc::clone(streams),
                None => {
                    let is_behind = Arc::clone(&self.is_behind);
                    let Ok(started) = Streams::start(Arc::clone(client), is_behind) else {
                        return Ok(None);
                    };
                    started.playback(waits);
                    Arc::clone(streams.insert(Arc::new(started)))
                }
            }
        };
        streams.open(path, hint).map(Some)
    }

    /// Says whether the player waits for sound.
    pub fn playback(&self, waits_for_sound: bool) {
        let streams = {
            let mut serving = lock(&self.serving);
            serving.waits = waits_for_sound;
            serving.streams.clone()
        };
        if let Some(streams) = streams {
            streams.playback(waits_for_sound);
        }
    }

    /// An address on this device where the app finds the cover at `path`. The
    /// server is asked only once that is loaded. None as for [Self::open_song].
    pub fn cover_url(self: &Arc<Self>, path: &DavPath) -> Option<String> {
        let mut serving = lock(&self.serving);
        if serving.closed {
            return None;
        }
        if serving.covers.is_none() {
            let server = Arc::downgrade(self);
            let fetch = move |path: &DavPath| {
                let server = server.upgrade().ok_or(Problem::Unreachable)?;
                covers::fetch(&server, path)
            };
            serving.covers = Covers::start(Box::new(fetch)).ok();
        }
        serving.covers.as_ref().map(|covers| covers.url(path))
    }

    /// Ends the songs that play, and opens no other: the account was left.
    pub fn close(&self) {
        let (songs, covers) = {
            let mut serving = lock(&self.serving);
            serving.closed = true;
            (
                [serving.streams.take(), serving.downloads.take()],
                serving.covers.take(),
            )
        };
        drop(covers);
        for streams in songs.into_iter().flatten() {
            streams.close();
        }
    }
}

impl Folders for Arc<Server> {
    fn list(&self, folder: &DavPath) -> Result<Listing, Problem> {
        self.client()?.list(folder)
    }

    fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem> {
        self.client()?.look_at(folder)
    }
}

impl Files for Arc<Server> {
    fn read_file(&self, path: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile> {
        self.client()?.read_file(path, from, to)
    }
}

pub struct Running {
    server: Arc<Server>,
    folder: String,
    account_key: String,
    index_file: String,
    pub control: Control,
    scan: Mutex<Option<Scan<Arc<Server>>>>,
}

impl Running {
    /// See [super::index::Index::open] for `account_key` and `index_file`.
    pub fn new(
        server: Arc<Server>,
        folder: String,
        account_key: String,
        index_file: String,
    ) -> Self {
        Running {
            control: Control::beside(Arc::clone(&server.is_behind)),
            server,
            folder,
            account_key,
            index_file,
            scan: Mutex::new(None),
        }
    }

    pub fn next(&self) -> Result<Batch, Halt> {
        let mut scan = self.scan.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(scan) = scan.as_mut() {
            return scan.next(&self.control);
        }
        let folder = DavPath::parse(&self.folder).ok_or(Halt::Server(Problem::Missing))?;
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |since| since.as_secs() as i64);
        scan.insert(Scan::open(
            Arc::clone(&self.server),
            Path::new(&self.index_file),
            &self.account_key,
            &folder,
            now,
            Pace::default(),
        )?)
        .next(&self.control)
    }
}
