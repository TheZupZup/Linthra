//! A server and a scan as the app holds them: made at once, and connected or
//! opened by the first question, on the thread that asks it.

use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use super::client::{Account, Client, Problem};
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::scan::{Batch, Control, Folders, Halt, Pace, Scan};

pub struct Server {
    account: Account,
    /// The system's trusted certificates are read when it is made.
    client: OnceLock<Result<Client, Problem>>,
}

impl Server {
    pub fn new(account: Account) -> Self {
        Server {
            account,
            client: OnceLock::new(),
        }
    }

    pub fn client(&self) -> Result<&Client, Problem> {
        self.client
            .get_or_init(|| Client::new(self.account.clone()))
            .as_ref()
            .map_err(Clone::clone)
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
