//! A server and a scan as the app holds them: made at once, and connected or
//! opened by the first question, on the thread that asks it.

use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use super::client::{Account, Client, File, NoFile, Problem};
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::scan::{Batch, Control, Folders, Halt, Pace, Scan};
use super::stream::Streams;
use super::tag_reader::Files;
use crate::local_server::lock;

pub struct Server {
    account: Account,
    /// The system's trusted certificates are read when it is made.
    client: OnceLock<Result<Arc<Client>, Problem>>,
    streams: Mutex<Playing>,
}

/// The songs the player was given an address for.
#[derive(Default)]
struct Playing {
    streams: Option<Arc<Streams>>,
    closed: bool,
}

impl Server {
    pub fn new(account: Account) -> Self {
        Server {
            account,
            client: OnceLock::new(),
            streams: Mutex::default(),
        }
    }

    pub fn client(&self) -> Result<&Arc<Client>, Problem> {
        self.client
            .get_or_init(|| Client::new(self.account.clone()).map(Arc::new))
            .as_ref()
            .map_err(Clone::clone)
    }

    /// An address on this device where the player finds the song at `path`.
    /// None once closed, or when this device lets nobody listen.
    pub fn open_song(&self, path: &DavPath) -> Result<Option<String>, Problem> {
        let client = self.client()?;
        let streams = {
            let mut playing = lock(&self.streams);
            if playing.closed {
                return Ok(None);
            }
            match &playing.streams {
                Some(streams) => Arc::clone(streams),
                None => match Streams::start(Arc::clone(client)) {
                    Ok(started) => Arc::clone(playing.streams.insert(Arc::new(started))),
                    Err(_) => return Ok(None),
                },
            }
        };
        streams.open(path).map(Some)
    }

    /// Ends the songs that play, and opens no other: the account was left.
    pub fn close(&self) {
        let streams = {
            let mut playing = lock(&self.streams);
            playing.closed = true;
            playing.streams.take()
        };
        if let Some(streams) = streams {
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
            server,
            folder,
            account_key,
            index_file,
            control: Control::default(),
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
