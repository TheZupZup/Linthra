//! Covers of a WebDAV server for the app, from an address on this device, as
//! [super::stream] does for songs and for the same reasons. The app loads and
//! keeps them like those of any other server.

use std::collections::{HashSet, VecDeque};
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, TcpStream};
use std::sync::{Arc, Condvar, Mutex, PoisonError};
use std::time::{Duration, Instant};

use super::client::{NoFile, Problem};
use super::cover::is_image;
use super::path::DavPath;
use super::tag_reader::{read_cover, Files};
use crate::artwork_cache::image_type;
use crate::local_server::{lock, read_request, refuse, token, LocalServer};

/// How many covers may be asked for at a time. A page of albums asks for all
/// of its covers at once.
const MAX_CONNECTIONS: usize = 128;

/// How many are fetched at a time.
const FETCHES: usize = 3;

/// The last few are kept: the app asks once to show a cover and once to save
/// it, moments apart. Not for long, as the file may be replaced.
const KEPT: usize = 8;
const KEPT_FOR: Duration = Duration::from_secs(10);
const KEPT_BYTES: usize = 16 << 20;

/// The largest image read.
const LARGEST: u64 = 16 << 20;

const TIMEOUT: Duration = Duration::from_secs(30);

/// A cover's bytes, or why there are none.
pub type Fetch = dyn Fn(&DavPath) -> Result<Vec<u8>, Problem> + Send + Sync;

/// Reads the cover at `path`: an image, or the one in a song.
pub fn fetch(server: &impl Files, path: &DavPath) -> Result<Vec<u8>, Problem> {
    if !is_image(&path.name()) {
        return read_cover(server, path)?.ok_or(Problem::Missing);
    }
    let file = match server.read_file(path, 0, None) {
        Ok(file) => file,
        Err(NoFile::PastTheEnd(_)) => return Err(Problem::Missing),
        Err(NoFile::Problem(problem)) => return Err(problem),
    };
    let mut image = Vec::new();
    let read = file.body.take(LARGEST + 1).read_to_end(&mut image);
    let length = image.len() as u64;
    if length > LARGEST {
        return Err(Problem::Missing);
    }
    if read.is_err() || file.size.is_some_and(|size| length < size) {
        return Err(Problem::Unreachable);
    }
    Ok(image)
}

/// Ends, with the covers still being loaded, when it is dropped.
pub struct Covers {
    server: LocalServer,
    token: String,
}

impl Covers {
    pub fn start(fetch: Box<Fetch>) -> io::Result<Self> {
        let token = token().ok_or(io::ErrorKind::Unsupported)?;
        let (known, desk) = (token.clone(), Desk::new(fetch));
        let here = Ipv4Addr::LOCALHOST;
        let server = LocalServer::start(here, here, MAX_CONNECTIONS, move |to, open| {
            serve(to, &known, &desk, || open.is_closed())
        })?;
        Ok(Covers { server, token })
    }

    /// Where the cover at `path` is found: an image, or a song with one in it.
    pub fn url(&self, path: &DavPath) -> String {
        format!(
            "http://{}/{}/{}",
            self.server.address(),
            self.token,
            path.as_str()
        )
    }
}

fn serve(
    mut to: &TcpStream,
    token: &str,
    desk: &Desk,
    is_closed: impl Fn() -> bool,
) -> io::Result<()> {
    to.set_write_timeout(Some(TIMEOUT))?;
    let request = match read_request(to, TIMEOUT)? {
        Ok(request) => request,
        Err(status) => return refuse(to, status),
    };
    let asked = request
        .target
        .strip_prefix('/')
        .and_then(|target| target.strip_prefix(token)?.strip_prefix('/'))
        .and_then(DavPath::parse);
    let Some(path) = asked else {
        return refuse(to, "404 Not Found");
    };
    let image = match desk.get(&path, is_closed) {
        Ok(image) => image,
        Err(status) => return refuse(to, status),
    };
    let Some(kind) = image_type(&image) else {
        return refuse(to, "404 Not Found");
    };
    write!(
        to,
        "HTTP/1.1 200 OK\r\nContent-Type: {kind}\r\nContent-Length: {}\r\n\
         Cache-Control: no-store\r\nConnection: close\r\n\r\n",
        image.len()
    )?;
    if request.head_only {
        return Ok(());
    }
    to.write_all(&image)
}

/// A cover, or the status that says why there is none.
type Image = Result<Arc<Vec<u8>>, &'static str>;

/// It may work the next time.
const FAILED: &str = "502 Bad Gateway";

/// Fetches covers a few at a time, and each once.
struct Desk {
    fetch: Box<Fetch>,
    state: Mutex<State>,
    done: Condvar,
}

struct Kept {
    name: String,
    image: Image,
    since: Instant,
}

#[derive(Default)]
struct State {
    fetching: HashSet<String>,
    kept: VecDeque<Kept>,
}

impl State {
    fn keep(&mut self, name: &str, image: &Image) {
        self.kept.push_back(Kept {
            name: name.to_owned(),
            image: image.clone(),
            since: Instant::now(),
        });
        let length = |kept: &Kept| kept.image.as_ref().map_or(0, |image| image.len());
        let mut bytes: usize = self.kept.iter().map(length).sum();
        while self.kept.len() > KEPT || (bytes > KEPT_BYTES && self.kept.len() > 1) {
            bytes -= self.kept.pop_front().as_ref().map_or(0, length);
        }
    }
}

impl Desk {
    fn new(fetch: Box<Fetch>) -> Self {
        Desk {
            fetch,
            state: Mutex::default(),
            done: Condvar::new(),
        }
    }

    fn get(&self, path: &DavPath, is_closed: impl Fn() -> bool) -> Image {
        let name = path.as_str();
        let mut state = lock(&self.state);
        loop {
            if is_closed() {
                return Err("503 Service Unavailable");
            }
            state.kept.retain(|kept| kept.since.elapsed() < KEPT_FOR);
            if let Some(kept) = state.kept.iter().find(|kept| kept.name == name) {
                return kept.image.clone();
            }
            if state.fetching.len() < FETCHES && !state.fetching.contains(name) {
                break;
            }
            state = self
                .done
                .wait(state)
                .unwrap_or_else(PoisonError::into_inner);
        }
        state.fetching.insert(name.to_owned());
        drop(state);

        let fetch = std::panic::AssertUnwindSafe(|| (self.fetch)(path));
        let answer = std::panic::catch_unwind(fetch).unwrap_or(Err(Problem::BadAnswer));

        let mut state = lock(&self.state);
        state.fetching.remove(name);
        let image = match answer {
            Ok(image) => Ok(Arc::new(image)),
            Err(Problem::Missing | Problem::Forbidden) => Err("404 Not Found"),
            Err(_) => Err(FAILED),
        };
        if image != Err(FAILED) {
            state.keep(name, &image);
        }
        self.done.notify_all();
        image
    }
}

#[cfg(test)]
#[path = "covers_test.rs"]
mod tests;
