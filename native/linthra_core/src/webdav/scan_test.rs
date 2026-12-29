//! The scan against servers made up here: trees of folders that change, fail,
//! lose a disk and go away while they are read.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use super::client::{File, NoFile, Problem};
use super::index;
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::scan::{Batch, Control, Folders, Halt, Pace, Scan};
use super::tag_reader::Files;
use crate::hash::sha256_hex;

const KEY: &str = "account";
const NOW: i64 = 1_800_000_000;

fn path(text: &str) -> DavPath {
    DavPath::parse(text).expect("a path")
}

/// A server, by the paths of its files. Folders exist while they hold one,
/// and those in `empty` always.
#[derive(Default)]
struct Nas {
    /// Each file with its version.
    files: BTreeMap<String, u32>,
    /// How often each file came or went. Nextcloud makes up a new ETag for
    /// every change, one that is undone included.
    changes: BTreeMap<String, u32>,
    empty: BTreeSet<String>,
    /// Folders on a disk of their own. Nextcloud marks what is on them.
    disks: BTreeSet<String>,
    unmounted: BTreeSet<String>,
    /// The album some songs are of, and how long the picture in them is.
    pictured: BTreeMap<String, (&'static str, usize)>,
    /// Whether it tells changes below a folder in the folder's ETag.
    nextcloud: bool,
    down: bool,
    /// Lists one thing less than there is here, and says so.
    garbles: Option<String>,
    /// How often each folder or file still fails, and how.
    faults: Mutex<HashMap<String, (u32, Problem)>>,
    listed: Mutex<Vec<String>>,
    /// The files whose tags were read.
    read: Mutex<Vec<String>>,
    looked: AtomicUsize,
    /// Goes down once it has been asked this often.
    dies_after: Option<usize>,
    /// The connection drops once it has been asked this often, for as many
    /// questions as the second says.
    cut: Option<(usize, AtomicUsize)>,
    /// How long each folder takes, and how many were asked for at once.
    distance: Duration,
    out: AtomicUsize,
    most_out: AtomicUsize,
    /// Told to stop once it has been asked this often.
    stops_after: Option<(usize, std::sync::Arc<Control>)>,
}

const ALWAYS: u32 = u32::MAX;

fn is_below(file: &str, folder: &str) -> bool {
    folder.is_empty()
        || file
            .strip_prefix(folder)
            .is_some_and(|rest| rest.starts_with('/'))
}

impl Nas {
    fn with(files: &[&str]) -> Self {
        let mut nas = Nas::default();
        for file in files {
            nas.files.insert((*file).to_owned(), 1);
        }
        nas
    }

    fn fail(&self, folder: &str, times: u32, problem: Problem) {
        self.faults
            .lock()
            .unwrap()
            .insert(folder.to_owned(), (times, problem));
    }

    fn heal(&self) {
        self.faults.lock().unwrap().clear();
    }

    fn take_listed(&self) -> Vec<String> {
        let mut listed = std::mem::take(&mut *self.listed.lock().unwrap());
        listed.sort();
        listed
    }

    fn visible(&self) -> impl Iterator<Item = (&String, &u32)> {
        self.files
            .iter()
            .filter(|(file, _)| !self.unmounted.iter().any(|disk| is_below(file, disk)))
    }

    fn songs(&self, root: &str) -> BTreeSet<String> {
        self.files
            .keys()
            .filter(|file| is_below(file, root))
            .map(|file| format!("webdav:{}", path(file).as_str()))
            .collect()
    }

    fn on_a_disk(&self, folder: &str) -> bool {
        self.disks
            .iter()
            .any(|disk| disk == folder || is_below(folder, disk))
    }

    fn folder(&self, folder: &str, child: DavPath) -> Resource {
        let etag = self.nextcloud.then(|| {
            // What is on another disk doesn't show in the ETag.
            let below: Vec<String> = self
                .visible()
                .chain(self.changes.iter())
                .filter(|(file, _)| {
                    is_below(file, folder) && (self.on_a_disk(folder) || !self.on_a_disk(file))
                })
                .map(|(file, version)| format!("{file} {version}"))
                .collect();
            sha256_hex(below.join("\n").as_bytes())
        });
        let letters = if self.on_a_disk(folder) {
            "RGDNVCKM"
        } else {
            "RGDNVCK"
        };
        Resource {
            path: child,
            is_folder: true,
            etag,
            permissions: self.nextcloud.then(|| letters.to_owned()),
            ..Resource::default()
        }
    }
}

impl Nas {
    /// How often it was asked for something.
    fn asked(&self) -> usize {
        self.listed.lock().unwrap().len() + self.read.lock().unwrap().len()
    }

    /// Whether it says what is asked about `name` now.
    fn answers(&self, name: &str) -> Result<(), Problem> {
        let asked = self.asked();
        if let Some((_, control)) = self.stops_after.as_ref().filter(|(n, _)| asked >= *n) {
            control.stop();
        }
        if self.down || self.dies_after.is_some_and(|n| asked > n) {
            return Err(Problem::Unreachable);
        }
        self.is_there()?;
        if let Some((times, problem)) = self.faults.lock().unwrap().get_mut(name) {
            if *times > 0 {
                *times = if *times == ALWAYS { ALWAYS } else { *times - 1 };
                return Err(problem.clone());
            }
        }
        Ok(())
    }

    /// Fails while the connection is cut.
    fn is_there(&self) -> Result<(), Problem> {
        let Some((_, left)) = self.cut.as_ref().filter(|(n, _)| self.asked() > *n) else {
            return Ok(());
        };
        match left.try_update(Ordering::Relaxed, Ordering::Relaxed, |n| n.checked_sub(1)) {
            Ok(_) => Err(Problem::Unreachable),
            Err(_) => Ok(()),
        }
    }

    fn take_read(&self) -> Vec<String> {
        let mut read = std::mem::take(&mut *self.read.lock().unwrap());
        read.sort();
        read
    }

    /// What the tags of each song say its title is.
    fn titles(&self) -> BTreeMap<String, String> {
        self.visible()
            .map(|(file, version)| {
                (
                    format!("webdav:{}", path(file).as_str()),
                    title(file, *version),
                )
            })
            .collect()
    }
}

fn title(file: &str, version: u32) -> String {
    format!("{file}, version {version}")
}

/// A FLAC with nothing in it but a title, or an album and a picture as well.
fn flac(title: &str, pictured: Option<&(&str, usize)>) -> Vec<u8> {
    let mut comments = vec![0; 4];
    let (album, picture) = pictured.copied().unwrap_or_default();
    comments.extend(2u32.to_le_bytes());
    for comment in [format!("TITLE={title}"), format!("ALBUM={album}")] {
        comments.extend((comment.len() as u32).to_le_bytes());
        comments.extend(comment.bytes());
    }
    let mut file = b"fLaC\x04".to_vec();
    file.extend(&(comments.len() as u32).to_be_bytes()[1..]);
    file.extend(comments);
    // A picture, or padding.
    file.push(if picture > 0 { 0x86 } else { 0x81 });
    file.extend(&(picture as u32).to_be_bytes()[1..]);
    file.resize(file.len() + picture, 0);
    file
}

impl Files for Nas {
    fn read_file(&self, file: &DavPath, from: u64, _: Option<u64>) -> Result<File, NoFile> {
        let name = file.label();
        self.read.lock().unwrap().push(name.clone());
        self.answers(&name)?;
        let Some((_, version)) = self.visible().find(|(file, _)| **file == name) else {
            return Err(Problem::Missing.into());
        };
        let bytes = flac(&title(&name, *version), self.pictured.get(&name));
        assert_eq!(from, 0);
        Ok(File {
            size: Some(bytes.len() as u64),
            body: Box::new(std::io::Cursor::new(bytes)),
            etag: None,
            modified: None,
            content_type: None,
            is_part: true,
        })
    }
}

impl Files for &Nas {
    fn read_file(&self, file: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile> {
        (**self).read_file(file, from, to)
    }
}

impl Folders for Nas {
    fn list(&self, folder: &DavPath) -> Result<Listing, Problem> {
        let name = folder.label();
        self.listed.lock().unwrap().push(name.clone());
        let out = self.out.fetch_add(1, Ordering::Relaxed) + 1;
        self.most_out.fetch_max(out, Ordering::Relaxed);
        std::thread::sleep(self.distance);
        self.out.fetch_sub(1, Ordering::Relaxed);
        self.answers(&name)?;
        let mut children = BTreeMap::new();
        let folders = self.empty.iter().map(|e| (format!("{e}/"), 0));
        let files = self
            .visible()
            .map(|(file, version)| (file.clone(), *version));
        // A disk that isn't mounted leaves the folder it was at.
        let disks = self.disks.iter().map(|disk| (format!("{disk}/"), 0));
        for (file, version) in files.chain(folders).chain(disks) {
            if !is_below(&file, &name) {
                continue;
            }
            let rest = file[name.len()..].trim_start_matches('/');
            match rest.split_once('/') {
                Some(("", _)) => {}
                Some((child, _)) => {
                    let whole = format!("{name}/{child}");
                    let resource = self.folder(whole.trim_start_matches('/'), path(child));
                    children.insert(child.to_owned(), resource);
                }
                None if rest.is_empty() => {}
                None => {
                    let resource = Resource {
                        path: path(rest),
                        etag: Some(version.to_string()),
                        modified: Some("Sun, 06 Nov 1994 08:49:37 GMT".into()),
                        ..Resource::default()
                    };
                    children.insert(rest.to_owned(), resource);
                }
            }
        }
        let there = name.is_empty() || self.empty.contains(&name) || self.disks.contains(&name);
        if children.is_empty() && !there {
            return Err(Problem::Missing);
        }
        let garbled = self.garbles.as_ref() == Some(&name);
        Ok(Listing {
            is_folder: true,
            itself: None,
            children: children.into_values().skip(garbled.into()).collect(),
            unreadable: garbled.into(),
        })
    }

    fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem> {
        self.looked.fetch_add(1, Ordering::Relaxed);
        if self.down || self.dies_after.is_some_and(|n| self.asked() > n) {
            return Err(Problem::Unreachable);
        }
        self.is_there()?;
        Ok(Some(self.folder(&folder.label(), DavPath::default())))
    }
}

impl Folders for &Nas {
    fn list(&self, folder: &DavPath) -> Result<Listing, Problem> {
        (**self).list(folder)
    }

    fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem> {
        (**self).look_at(folder)
    }
}

/// The index of one test, deleted with it.
struct Place(PathBuf);

impl Place {
    fn new() -> Self {
        static COUNT: AtomicU64 = AtomicU64::new(0);
        let count = COUNT.fetch_add(1, Ordering::Relaxed);
        Place(std::env::temp_dir().join(format!("linthra_dav_{}_{count}", std::process::id())))
    }
}

impl Drop for Place {
    fn drop(&mut self) {
        index::remove(&self.0);
    }
}

/// The library as the app keeps it: songs go in as they come, and those a
/// scan didn't see go only after one that left nothing out and saw some.
#[derive(Default)]
struct Library {
    songs: BTreeSet<String>,
    lost: BTreeSet<String>,
    titles: BTreeMap<String, String>,
}

fn pace(batch: usize) -> Pace {
    Pace {
        first_batch: batch,
        batch,
        first_wait: Duration::ZERO,
        wait: Duration::ZERO,
        pauses: vec![Duration::ZERO; 2],
        outage: Vec::new(),
    }
}

fn open<'a>(nas: &'a Nas, place: &Place, root: &str, now: i64) -> Scan<&'a Nas> {
    Scan::open(nas, &place.0, KEY, &path(root), now, pace(2)).expect("a scan")
}

impl Library {
    fn sync(&mut self, mut scan: Scan<&Nas>, control: &Control) -> Result<Batch, Halt> {
        let (mut seen, mut again) = (BTreeSet::new(), BTreeSet::new());
        self.lost.clear();
        loop {
            let batch = scan.next(control)?;
            for song in &batch.songs {
                // Once as it is found, and again once its tags are read.
                if !seen.insert(song.uri.clone()) {
                    assert!(again.insert(song.uri.clone()), "{} came thrice", song.uri);
                }
                self.songs.insert(song.uri.clone());
                self.titles.insert(song.uri.clone(), song.title.clone());
            }
            if !batch.finished {
                continue;
            }
            assert_eq!(batch.untagged, 0);
            if batch.unread == 0 && !seen.is_empty() {
                self.lost = self.songs.difference(&seen).cloned().collect();
                self.songs = seen;
            }
            return Ok(batch);
        }
    }

    fn scan(&mut self, nas: &Nas, place: &Place) -> Result<Batch, Halt> {
        self.sync(open(nas, place, "", NOW), &Control::default())
    }
}

#[test]
fn every_song_is_found_once_and_nothing_else_is() {
    let mut nas = Nas::with(&[
        "A/B/01 x.flac",
        "A/B/02 y.mp3",
        "A/B/cover.jpg",
        "A/@eaDir/01 x.flac",
        "A/.trash/z.mp3",
        "top.ogg",
        "deep/er/and/deeper/still/song.opus",
    ]);
    nas.empty.insert("nothing".into());
    let (place, mut library) = (Place::new(), Library::default());
    let end = library.scan(&nas, &place).unwrap();
    assert_eq!((end.waiting, end.unread), (0, 0));
    let expected: BTreeSet<String> = [
        "webdav:A/B/01%20x.flac",
        "webdav:A/B/02%20y.mp3",
        "webdav:top.ogg",
        "webdav:deep/er/and/deeper/still/song.opus",
    ]
    .map(str::to_owned)
    .into();
    assert_eq!(library.songs, expected);
}

#[test]
fn songs_that_are_gone_go_after_a_scan_that_saw_everything() {
    let mut nas = Nas::with(&["A/1.mp3", "A/2.mp3", "B/C/3.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    nas.files.remove("A/2.mp3");
    nas.files.remove("B/C/3.mp3");
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn a_folder_that_fails_costs_no_song() {
    for problem in [
        Problem::TimedOut,
        Problem::Forbidden,
        Problem::Missing,
        Problem::ServerError(500),
        Problem::BadAnswer,
        Problem::LoginRefused,
    ] {
        let mut nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3"]);
        let (place, mut library) = (Place::new(), Library::default());
        library.scan(&nas, &place).unwrap();
        nas.fail("B", ALWAYS, problem.clone());
        nas.files.remove("C/3.mp3");
        nas.files.insert("C/4.mp3".into(), 1);
        let end = library.scan(&nas, &place).unwrap();
        assert_eq!(end.unread, 1, "{problem:?}");
        // The others are read, and nothing goes.
        assert_eq!(library.songs.len(), 4, "{problem:?}");
        nas.heal();
        library.scan(&nas, &place).unwrap();
        assert_eq!(library.songs, nas.songs(""), "{problem:?}");
    }
}

#[test]
fn a_folder_that_was_never_open_to_the_account_holds_nothing_up() {
    let mut nas = Nas::with(&["A/1.mp3", "A/2.mp3", "private/3.mp3"]);
    nas.fail("private", ALWAYS, Problem::Forbidden);
    let (place, mut library) = (Place::new(), Library::default());
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 0);
    nas.files.remove("A/2.mp3");
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, BTreeSet::from(["webdav:A/1.mp3".to_owned()]));
}

#[test]
fn an_entry_nobody_can_read_costs_no_song() {
    let mut nas = Nas::with(&["A/1.mp3", "A/2.mp3", "B/3.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    nas.garbles = Some("A".into());
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 1);
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn what_failed_before_a_cut_is_read_after_it() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3", "D/4.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    nas.fail("A", ALWAYS, Problem::Forbidden);
    let mut scan = Scan::open(&nas, &place.0, KEY, &path(""), NOW, pace(2)).unwrap();
    scan.next(&Control::default()).unwrap();
    drop(scan);
    nas.heal();
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 0);
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn a_failure_that_passes_is_asked_again() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3"]);
    nas.fail("A", 2, Problem::TimedOut);
    let (place, mut library) = (Place::new(), Library::default());
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 0);
    assert_eq!(nas.take_listed(), ["", "A", "A", "A", "B"]);
    // One that won't pass isn't.
    nas.fail("A", ALWAYS, Problem::Missing);
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_listed(), ["", "A", "B"]);
}

/// The connection is gone for longer than a folder is asked about, wherever in
/// the scan that happens.
#[test]
fn a_cut_that_ends_costs_nothing() {
    let files: Vec<String> = (0..30).map(|n| format!("{n:02}/x.flac")).collect();
    for start in 1..58 {
        let mut nas = Nas::with(&files.iter().map(String::as_str).collect::<Vec<_>>());
        nas.cut = Some((start, AtomicUsize::new(20)));
        let (place, mut library) = (Place::new(), Library::default());
        let pace = Pace {
            outage: vec![Duration::ZERO; 20],
            ..pace(10)
        };
        let scan = Scan::open(&nas, &place.0, KEY, &path(""), NOW, pace).unwrap();
        let end = library.sync(scan, &Control::default()).unwrap();
        assert_eq!((end.unread, end.untagged), (0, 0), "cut at {start}");
        assert_eq!(library.titles, nas.titles(), "cut at {start}");
    }
}

#[test]
fn a_far_away_server_is_asked_for_several_folders_at_once() {
    let files: Vec<String> = (0..80).map(|n| format!("{n:02}/x.mp3")).collect();
    for (streaming, expected) in [(false, 6), (true, 1)] {
        let mut nas = Nas::with(&files.iter().map(String::as_str).collect::<Vec<_>>());
        nas.distance = Duration::from_millis(20);
        let control = Control::default();
        control.playback(streaming, false);
        let (place, mut library) = (Place::new(), Library::default());
        let pace = Pace {
            wait: Duration::from_secs(9),
            first_wait: Duration::from_secs(9),
            ..pace(100)
        };
        let scan = Scan::open(&nas, &place.0, KEY, &path(""), NOW, pace).unwrap();
        library.sync(scan, &control).unwrap();
        assert_eq!(library.songs, nas.songs(""));
        assert_eq!(nas.most_out.load(Ordering::Relaxed), expected);
    }
}

#[test]
fn a_disk_that_is_not_mounted_costs_no_song() {
    let mut nas = Nas::with(&["disk/A/1.mp3", "disk/B/2.mp3", "home/C/3.mp3"]);
    nas.disks.insert("disk".into());
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    nas.unmounted.insert("disk".into());
    // Not the next time either: an empty folder stays empty.
    for _ in 0..3 {
        assert_eq!(library.scan(&nas, &place).unwrap().unread, 1);
        assert_eq!(library.songs, nas.songs(""));
    }
    nas.unmounted.clear();
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 0);
    // An album emptied by hand is only that.
    nas.files.remove("home/C/3.mp3");
    nas.empty.insert("home/C".into());
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn a_server_that_goes_away_ends_the_scan_and_the_next_one_goes_on() {
    let files: Vec<String> = (0..40).map(|n| format!("{n:02}/x.mp3")).collect();
    let mut nas = Nas::with(&files.iter().map(String::as_str).collect::<Vec<_>>());
    nas.dies_after = Some(14);
    let (place, mut library) = (Place::new(), Library::default());
    let halt = library.scan(&nas, &place).unwrap_err();
    assert_eq!(halt, Halt::Server(Problem::Unreachable));
    assert!(!library.songs.is_empty());
    let before: BTreeSet<String> = nas.take_listed().into_iter().take(13).collect();
    nas.dies_after = None;
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
    let after = nas.take_listed();
    assert!(after.len() < 40, "read from the start: {}", after.len());
    assert!(!after.contains(&String::new()), "the root again");
    assert!(!before.is_empty());
}

#[test]
fn a_scan_cut_off_long_ago_starts_over() {
    let mut nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    let mut scan = open(&nas, &place, "", NOW);
    scan.next(&Control::default()).unwrap();
    drop(scan);
    nas.files.remove("A/1.mp3");
    nas.files.insert("A/4.mp3".into(), 1);
    // The clock set back is no reason to go on either.
    for now in [NOW + 86_400, NOW - 1] {
        nas.take_listed();
        library
            .sync(open(&nas, &place, "", now), &Control::default())
            .unwrap();
        assert_eq!(library.songs, nas.songs(""));
        assert_eq!(nas.take_listed(), ["", "A", "B", "C"]);
    }
}

#[test]
fn a_batch_that_was_never_saved_comes_again() {
    let nas = Nas::with(&["A/1.mp3", "A/2.mp3", "A/3.mp3", "A/4.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    let mut scan = open(&nas, &place, "", NOW);
    assert_eq!(scan.next(&Control::default()).unwrap().songs.len(), 2);
    drop(scan);
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn nextcloud_is_asked_only_about_what_changed() {
    let mut nas = Nas::with(&["A/B/1.mp3", "A/C/2.mp3", "D/E/3.mp3", "D/F/4.mp3"]);
    nas.nextcloud = true;
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_listed().len(), 7);
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_listed(), [""; 0]);
    assert_eq!(library.songs, nas.songs(""));
    *nas.files.get_mut("A/C/2.mp3").unwrap() += 1;
    nas.files.remove("D/F/4.mp3");
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_listed(), ["", "A", "A/C", "D"]);
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn a_disk_mounted_into_nextcloud_is_always_looked_into() {
    let mut nas = Nas::with(&["A/1.mp3", "A/disk/B/2.mp3", "C/3.mp3"]);
    nas.nextcloud = true;
    nas.disks.insert("A/disk".into());
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    nas.take_listed();
    // Nothing above it shows that it came.
    nas.files.insert("A/disk/B/4.mp3".into(), 1);
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
    assert_eq!(nas.take_listed(), ["", "A", "A/disk", "A/disk/B"]);
}

#[test]
fn nextcloud_reads_again_what_it_failed_to_read() {
    let mut nas = Nas::with(&["A/B/1.mp3", "A/C/2.mp3", "D/3.mp3"]);
    nas.nextcloud = true;
    nas.fail("A/B", ALWAYS, Problem::ServerError(500));
    let (place, mut library) = (Place::new(), Library::default());
    assert_eq!(library.scan(&nas, &place).unwrap().unread, 1);
    nas.heal();
    nas.take_listed();
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_listed(), ["", "A", "A/B"]);
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn another_account_or_folder_starts_from_nothing() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3"]);
    let place = Place::new();
    Library::default().scan(&nas, &place).unwrap();
    let mut library = Library::default();
    library
        .sync(open(&nas, &place, "A", NOW), &Control::default())
        .unwrap();
    assert_eq!(library.songs, nas.songs("A"));
    let other = Nas::with(&["Z/9.mp3"]);
    let mut library = Library::default();
    let scan = Scan::open(&other, &place.0, "other", &path(""), NOW, pace(2)).unwrap();
    library.sync(scan, &Control::default()).unwrap();
    assert_eq!(library.songs, other.songs(""));
}

#[test]
fn a_cut_off_scan_goes_on_for_nobody_else() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3", "B/3.mp3", "C/4.mp3", "D/5.mp3"]);
    for (key, root) in [("other", ""), (KEY, "B")] {
        let place = Place::new();
        let mut scan = open(&nas, &place, "", NOW);
        scan.next(&Control::default()).unwrap();
        drop(scan);
        nas.take_listed();
        let mut library = Library::default();
        let scan = Scan::open(&nas, &place.0, key, &path(root), NOW, pace(2)).unwrap();
        library.sync(scan, &Control::default()).unwrap();
        assert_eq!(library.songs, nas.songs(root));
        assert_eq!(nas.take_listed()[0], root);
    }
}

#[test]
fn a_newer_scan_or_a_sign_out_ends_the_older_one() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3", "D/4.mp3"]);
    let place = Place::new();
    let control = Control::default();
    let mut old = open(&nas, &place, "", NOW);
    old.next(&control).unwrap();
    let new = open(&nas, &place, "", NOW);
    assert_eq!(old.next(&control), Err(Halt::Stopped));
    let mut library = Library::default();
    library.sync(new, &control).unwrap();
    assert_eq!(library.songs, nas.songs(""));

    let mut scan = open(&nas, &place, "", NOW);
    scan.next(&control).unwrap();
    index::forget(&place.0).unwrap();
    assert_eq!(scan.next(&control), Err(Halt::Stopped));
    let left = std::fs::read(&place.0).unwrap();
    let left = String::from_utf8_lossy(&left);
    assert!(!left.contains("4.mp3"), "a path stayed in the file");
}

#[test]
fn a_damaged_index_is_started_over() {
    let nas = Nas::with(&["A/1.mp3"]);
    let place = Place::new();
    std::fs::write(&place.0, b"this is no database, it only has its name").unwrap();
    let mut library = Library::default();
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
    // One of another version too.
    let db = rusqlite::Connection::open(&place.0).unwrap();
    db.execute_batch("DROP TABLE files; PRAGMA user_version = 99;")
        .unwrap();
    drop(db);
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
    std::fs::write(&place.0, b"nor is this one any more").unwrap();
    index::forget(&place.0).unwrap();
    assert!(!place.0.exists());
}

#[test]
fn an_index_that_breaks_during_a_scan_is_gone_for_the_next_one() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3"]);
    let (place, mut library) = (Place::new(), Library::default());
    let mut scan = open(&nas, &place, "", NOW);
    scan.next(&Control::default()).unwrap();
    let db = rusqlite::Connection::open(&place.0).unwrap();
    db.execute_batch("DROP TABLE files;").unwrap();
    assert_eq!(scan.next(&Control::default()), Err(Halt::Device));
    assert!(!place.0.exists());
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn an_index_somebody_writes_to_is_not_a_damaged_one() {
    let nas = Nas::with(&["A/1.mp3"]);
    let place = Place::new();
    Library::default().scan(&nas, &place).unwrap();
    let db = rusqlite::Connection::open(&place.0).unwrap();
    db.execute_batch("BEGIN IMMEDIATE;").unwrap();
    let opened = Scan::open(&nas, &place.0, KEY, &path(""), NOW, pace(2));
    assert!(matches!(opened, Err(Halt::Device)));
    assert!(place.0.exists());
}

#[test]
fn a_link_that_leads_back_up_ends_somewhere() {
    let mut loops = String::from("x.mp3");
    for _ in 0..200 {
        loops.insert_str(0, "again/");
    }
    let nas = Nas::with(&["A/1.mp3", &loops]);
    let (place, mut library) = (Place::new(), Library::default());
    let end = library.scan(&nas, &place).unwrap();
    assert_eq!(end.unread, 1);
    assert!(nas.take_listed().len() < 40);
}

#[test]
fn playback_goes_first() {
    let nas = Nas::with(&["A/1.mp3", "B/2.mp3", "C/3.mp3"]);
    let place = Place::new();
    let control = std::sync::Arc::new(Control::default());
    control.playback(true, true);
    let mut scan = open(&nas, &place, "", NOW);
    std::thread::scope(|threads| {
        let running = threads.spawn(|| scan.next(&control));
        std::thread::sleep(Duration::from_millis(200));
        assert_eq!(nas.take_listed(), [""; 0]);
        assert!(!running.is_finished());
        // With one reader left, every folder is still read.
        control.playback(true, false);
        assert!(running.join().unwrap().is_ok());
    });
    let mut library = Library::default();
    library.sync(open(&nas, &place, "", NOW), &control).unwrap();
    assert_eq!(library.songs, nas.songs(""));
}

#[test]
fn a_scan_told_to_stop_does_so_while_it_waits() {
    let nas = Nas::with(&["A/1.mp3"]);
    let place = Place::new();
    let control = Control::default();
    control.playback(true, true);
    let mut scan = open(&nas, &place, "", NOW);
    std::thread::scope(|threads| {
        let running = threads.spawn(|| scan.next(&control));
        std::thread::sleep(Duration::from_millis(50));
        control.stop();
        assert_eq!(running.join().unwrap(), Err(Halt::Stopped));
    });
}

#[test]
fn tags_come_once_the_library_is_whole() {
    let nas = Nas::with(&["A/B/1.flac", "A/B/2.flac", "C/3.flac"]);
    let place = Place::new();
    let hour = Duration::from_secs(3600);
    let pace = Pace {
        first_wait: hour,
        wait: hour,
        ..pace(9)
    };
    let mut scan = Scan::open(&nas, &place.0, KEY, &path(""), NOW, pace).unwrap();
    let mut titles = || {
        let batch = scan.next(&Control::default()).unwrap();
        let titles: Vec<String> = batch.songs.into_iter().map(|song| song.title).collect();
        (titles, batch.untagged, batch.finished)
    };
    let by_name = ["1", "2", "3"].map(str::to_owned).to_vec();
    assert_eq!(titles(), (by_name, 3, false));
    let by_tags = nas.titles().into_values().collect();
    assert_eq!(titles(), (by_tags, 0, true));
}

#[test]
fn only_what_is_new_or_changed_is_read_again() {
    let mut nas = Nas::with(&["A/1.flac", "A/2.flac", "A/3.flac"]);
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_read().len(), 3);
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_read(), [""; 0]);
    assert_eq!(library.titles, nas.titles());
    nas.files.insert("A/2.flac".into(), 2);
    nas.files.insert("A/4.flac".into(), 1);
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_read(), ["A/2.flac", "A/4.flac"]);
    assert_eq!(library.titles, nas.titles());
}

#[test]
fn a_changed_song_keeps_its_title_until_the_new_one_is_read() {
    let mut nas = Nas::with(&["A/1.flac"]);
    let (place, mut library) = (Place::new(), Library::default());
    library.scan(&nas, &place).unwrap();
    let before = nas.titles();
    nas.files.insert("A/1.flac".into(), 2);
    nas.fail("A/1.flac", ALWAYS, Problem::Forbidden);
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.titles, before);
    // The next scan tries again.
    nas.heal();
    library.scan(&nas, &place).unwrap();
    assert_eq!(library.titles, nas.titles());
}

#[test]
fn a_song_whose_tags_cannot_be_read_costs_nothing_else() {
    let nas = Nas::with(&["A/1.flac", "A/2.flac"]);
    let (place, mut library) = (Place::new(), Library::default());
    nas.fail("A/1.flac", ALWAYS, Problem::ServerError(500));
    let end = library.scan(&nas, &place).unwrap();
    assert_eq!((end.unread, end.untagged), (0, 0));
    assert_eq!(library.titles["webdav:A/1.flac"], "1");
    assert_eq!(library.titles["webdav:A/2.flac"], title("A/2.flac", 1));
    nas.take_read();
    nas.heal();
    library.scan(&nas, &place).unwrap();
    assert_eq!(nas.take_read(), ["A/1.flac"]);
    assert_eq!(library.titles, nas.titles());
}

#[test]
fn tags_read_before_a_cut_are_not_read_after_it() {
    let files: Vec<String> = (0..40).map(|n| format!("A/{n}.flac")).collect();
    let files: Vec<&str> = files.iter().map(String::as_str).collect();
    let mut nas = Nas::with(&files);
    nas.dies_after = Some(20);
    let (place, mut library) = (Place::new(), Library::default());
    let end = library.scan(&nas, &place);
    assert_eq!(end, Err(Halt::Server(Problem::Unreachable)));
    // All of them are there by then.
    assert_eq!(library.songs, nas.songs(""));
    nas.dies_after = None;
    nas.take_read();
    library.scan(&nas, &place).unwrap();
    assert!(nas.take_read().len() < 30);
    assert_eq!(library.titles, nas.titles());
}

/// The cover each song ends up with, in scans that show `batch` at a time.
fn covers(nas: &Nas, place: &Place, batch: usize) -> BTreeMap<String, Option<String>> {
    let mut scan = Scan::open(nas, &place.0, KEY, &path(""), NOW, pace(batch)).unwrap();
    let mut covers = BTreeMap::new();
    loop {
        let batch = scan.next(&Control::default()).unwrap();
        for song in batch.songs {
            // Which version it is of is told apart below.
            let cover = song.cover.map(|cover| {
                let (file, version) = cover.split_once('#').unwrap();
                assert_eq!(version.len(), 8);
                file.strip_prefix("webdav-cover:").unwrap().to_owned()
            });
            covers.insert(song.uri["webdav:".len()..].to_owned(), cover);
        }
        if batch.finished {
            return covers;
        }
    }
}

fn expect(covers: &BTreeMap<String, Option<String>>, all: &[(&str, Option<&str>)]) {
    let covers: Vec<_> = covers
        .iter()
        .map(|(song, cover)| (song.as_str(), cover.as_deref()))
        .collect();
    assert_eq!(covers, all);
}

#[test]
fn an_image_in_the_folder_is_the_cover_of_all_in_it() {
    let mut nas = Nas::with(&[
        "A/One/1.flac",
        "A/One/back.jpg",
        "A/One/cover.jpg",
        "A/Two/CD1/1.flac",
        "A/Two/CD2/1.flac",
        "A/Two/CD2/folder.png",
        "A/Two/folder.jpg",
        "A/Two/Live/1.flac",
        "A/folder.jpg",
    ]);
    // It goes before what is in the songs.
    nas.pictured.insert("A/One/1.flac".into(), ("One", 40));
    let place = Place::new();
    let found = covers(&nas, &place, 100);
    let all = [
        ("A/One/1.flac", Some("A/One/cover.jpg")),
        ("A/Two/CD1/1.flac", Some("A/Two/folder.jpg")),
        ("A/Two/CD2/1.flac", Some("A/Two/CD2/folder.png")),
        // The one of the artist is nobody's album's.
        ("A/Two/Live/1.flac", None),
    ];
    expect(&found, &all);
    // One that was taken away isn't shown any more.
    nas.files.remove("A/One/cover.jpg");
    nas.files.remove("A/Two/CD2/folder.png");
    let found = covers(&nas, &place, 100);
    assert_eq!(found["A/One/1.flac"].as_deref(), Some("A/One/1.flac"));
    assert_eq!(
        found["A/Two/CD2/1.flac"].as_deref(),
        Some("A/Two/folder.jpg")
    );
}

#[test]
fn songs_of_an_album_share_the_picture_that_is_in_all_of_them() {
    let mut nas = Nas::with(&["A/1.flac", "A/2.flac", "A/3.flac", "A/4.flac", "A/5.flac"]);
    nas.files.insert("B/1.flac".into(), 1);
    for (song, album, picture) in [
        ("A/2.flac", "One", 40),
        ("A/3.flac", "One", 40),
        // Another picture, and another album.
        ("A/4.flac", "One", 41),
        ("A/5.flac", "Two", 40),
        ("A/1.flac", "One", 0),
        ("B/1.flac", "One", 0),
    ] {
        nas.pictured.insert(song.into(), (album, picture));
    }
    let all = [
        ("A/1.flac", Some("A/2.flac")),
        ("A/2.flac", Some("A/2.flac")),
        ("A/3.flac", Some("A/2.flac")),
        ("A/4.flac", Some("A/4.flac")),
        ("A/5.flac", Some("A/5.flac")),
        ("B/1.flac", None),
    ];
    // The first is handed over before the picture of the second is known.
    for batch in [1, 2, 100] {
        expect(&covers(&nas, &Place::new(), batch), &all);
    }
}

#[test]
fn a_song_without_a_picture_shows_one_that_is_found_much_later() {
    let files: Vec<String> = (10..40).map(|n| format!("A/{n}.flac")).collect();
    let files: Vec<&str> = files.iter().map(String::as_str).collect();
    let mut nas = Nas::with(&files);
    for file in &files {
        nas.pictured.insert((*file).into(), ("One", 0));
    }
    nas.pictured.insert("A/38.flac".into(), ("One", 40));
    let all: Vec<_> = files.iter().map(|f| (*f, Some("A/38.flac"))).collect();
    expect(&covers(&nas, &Place::new(), 1), &all);
}

#[test]
fn songs_without_an_album_show_only_their_own_picture() {
    let mut nas = Nas::with(&["1.flac", "2.flac", "3.flac"]);
    nas.pictured.insert("1.flac".into(), ("", 40));
    nas.pictured.insert("3.flac".into(), ("", 40));
    let all = [
        ("1.flac", Some("1.flac")),
        ("2.flac", None),
        ("3.flac", Some("3.flac")),
    ];
    expect(&covers(&nas, &Place::new(), 100), &all);
}

#[test]
fn a_replaced_cover_is_told_from_the_one_before() {
    let mut nas = Nas::with(&["A/1.flac", "A/cover.jpg"]);
    let place = Place::new();
    let cover = |nas: &Nas| {
        let mut scan = open(nas, &place, "", NOW);
        let mut last = None;
        loop {
            let batch = scan.next(&Control::default()).unwrap();
            last = batch
                .songs
                .into_iter()
                .next()
                .map_or(last, |song| song.cover);
            if batch.finished {
                return last.unwrap();
            }
        }
    };
    let before = cover(&nas);
    assert_eq!(cover(&nas), before);
    nas.files.insert("A/cover.jpg".into(), 2);
    assert_ne!(cover(&nas), before);
}

#[test]
fn a_cover_is_kept_while_its_folder_cannot_be_read() {
    let nas = Nas::with(&["A/CD1/1.flac", "A/cover.jpg"]);
    let place = Place::new();
    let all = [("A/CD1/1.flac", Some("A/cover.jpg"))];
    expect(&covers(&nas, &place, 100), &all);
    nas.fail("A", ALWAYS, Problem::ServerError(500));
    covers(&nas, &place, 100);
    nas.heal();
    expect(&covers(&nas, &place, 100), &all);

    // It may be the entry that can't be read.
    let mut nas = Nas::with(&["B/cover.jpg", "B/song.flac"]);
    covers(&nas, &place, 100);
    nas.garbles = Some("B".into());
    let all = [("B/song.flac", Some("B/cover.jpg"))];
    expect(&covers(&nas, &place, 100), &all);
}

/// A small generator, so a run can be told by its number.
struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: u64) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        (z ^ (z >> 31)) % sides
    }
}

/// Changes, faults, cuts and scans in any order. No song that stayed on the
/// server is ever lost, and a scan that left nothing out has them all right:
/// as they were when it began, for one that went on after a cut.
///
/// `WEBDAV_RUNS` widens it.
#[test]
fn no_order_of_trouble_loses_a_song() {
    let runs = std::env::var("WEBDAV_RUNS").map_or(150, |n| n.parse().unwrap());
    for seed in 0..runs {
        run(seed);
    }
}

fn run(seed: u64) {
    let mut dice = Dice(seed);
    let (place, mut library) = (Place::new(), Library::default());
    let mut nas = Nas {
        nextcloud: dice.roll(2) == 0,
        ..Nas::default()
    };
    if dice.roll(2) == 0 {
        nas.disks
            .insert(if dice.roll(2) == 0 { "0" } else { "1/0" }.into());
    }
    let mut now = NOW;
    let mut touched = BTreeSet::new();
    // All that changed since the last scan that left nothing out.
    let mut unsettled = BTreeSet::new();
    let mut cut = false;
    let folder = |dice: &mut Dice| -> String {
        let depth = 2 + dice.roll(2);
        let names: Vec<String> = (0..depth).map(|_| dice.roll(3).to_string()).collect();
        names.join("/")
    };
    for step in 0..12 {
        for _ in 0..dice.roll(6) {
            let file = format!("{}/{}.mp3", folder(&mut dice), dice.roll(3));
            // On a disk, songs sit in folders of it.
            let direct = nas.disks.iter().any(|disk| {
                file.strip_prefix(&format!("{disk}/"))
                    .is_some_and(|f| !f.contains('/'))
            });
            if direct {
                continue;
            }
            touched.insert(format!("webdav:{file}"));
            unsettled.insert(format!("webdav:{file}"));
            *nas.changes.entry(file.clone()).or_insert(0) += 1;
            match dice.roll(3) {
                0 => {
                    nas.files.remove(&file);
                }
                _ => *nas.files.entry(file).or_insert(0) += 1,
            }
        }
        if dice.roll(4) == 0 {
            nas.heal();
        }
        if dice.roll(3) == 0 {
            let problem = match dice.roll(4) {
                0 => Problem::Forbidden,
                1 => Problem::TimedOut,
                2 => Problem::Missing,
                _ => Problem::ServerError(503),
            };
            let times = [1, 2, 3, ALWAYS][dice.roll(4) as usize];
            let mut place = folder(&mut dice);
            if dice.roll(2) == 0 {
                place = format!("{place}/{}.mp3", dice.roll(3));
            }
            nas.fail(&place, times, problem);
        }
        nas.unmounted.clear();
        if dice.roll(4) == 0 {
            nas.unmounted = nas.disks.clone();
        }
        nas.take_listed();
        nas.down = dice.roll(10) == 0;
        nas.dies_after = (dice.roll(4) == 0).then(|| dice.roll(12) as usize);
        let control = std::sync::Arc::new(Control::default());
        nas.stops_after =
            (dice.roll(4) == 0).then(|| (1 + dice.roll(12) as usize, control.clone()));
        let long = dice.roll(2) == 1;
        now += if long { 90_000 } else { 60 };
        if long || !cut {
            // This one starts from the beginning.
            touched.clear();
        }
        touched.extend(nas.unmounted.iter().flat_map(|disk| nas.songs(disk)));
        let end = library.sync(open(&nas, &place, "", now), &control);
        let there = nas.songs("");
        let context = format!("seed {seed}, step {step}: {end:?}");
        let closed: BTreeSet<String> = nas
            .faults
            .lock()
            .unwrap()
            .iter()
            .filter(|(_, (_, problem))| *problem == Problem::Forbidden)
            .flat_map(|(folder, _)| nas.songs(folder))
            .collect();
        // A scan that couldn't take it out saw that it was gone, and it came
        // back where the account may not look.
        let came_back = |song: &String| closed.contains(song) && unsettled.contains(song);
        let mut lost = library.lost.intersection(&there);
        assert!(
            lost.all(|song| touched.contains(song) || came_back(song)),
            "{context}"
        );
        cut = end.is_err();
        if end.as_ref().is_ok_and(|end| end.unread == 0) {
            unsettled.clear();
        }
        if let Ok(end) = end {
            if end.unread == 0 && nas.unmounted.is_empty() && !there.is_empty() {
                for song in there.symmetric_difference(&library.songs) {
                    let known = closed.contains(song) || touched.contains(song);
                    assert!(known, "{context} {song}");
                }
                let faults = nas.faults.lock().unwrap();
                for (song, title) in nas.titles() {
                    let failed = faults.keys().any(|at| song[7..].starts_with(at.as_str()));
                    if !failed && !touched.contains(&song) {
                        assert_eq!(library.titles.get(&song), Some(&title), "{context}");
                    }
                }
            }
        }
    }
}

#[test]
fn a_song_that_needs_all_of_the_connection_gets_it() {
    use std::sync::atomic::{AtomicBool, Ordering};
    let is_crowded = std::sync::Arc::new(AtomicBool::new(true));
    let control = std::sync::Arc::new(Control::beside(std::sync::Arc::clone(&is_crowded)));
    // All but the last reader leave.
    assert!(!control.turn(1));
    let last = std::sync::Arc::clone(&control);
    let last = std::thread::spawn(move || last.turn(0));
    std::thread::sleep(std::time::Duration::from_millis(200));
    assert!(!last.is_finished());
    is_crowded.store(false, Ordering::Relaxed);
    assert!(last.join().unwrap());
    assert!(control.turn(1));
}
