//! The offline audio files (`FileSystemOfflineFileStore`,
//! lib/data/repositories/): a download is written to a `.part` temp file as
//! it arrives and renamed into place only once every byte is there, so the
//! player only ever sees a whole file or none, and a leftover temp is swept
//! at the next launch.
//!
//! Names are written as Dart wrote them (test/fixtures/offline_file_name_cases.txt):
//! a track id and an extension as UTF-16 code units, every one that isn't an
//! ASCII letter, digit, `_` or `-` (a letter or digit for the extension) a
//! `_` (dropped), so a name never leaves the folder.

use std::collections::BTreeSet;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const TEMP_SUFFIX: &str = ".part";

fn id_safe(u: u16) -> bool {
    u8::try_from(u).is_ok_and(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// A track id as a file name: each code unit that isn't safe a `_`.
pub fn safe_id(track_id: &[u16]) -> String {
    track_id
        .iter()
        .map(|&u| {
            if id_safe(u) {
                char::from(u8::try_from(u).unwrap_or(b'_'))
            } else {
                '_'
            }
        })
        .collect()
}

/// The published name of a track's file: its safe id, then `.` and the
/// extension's letters and digits when an extension is given.
pub fn file_name_for(track_id: &[u16], extension: Option<&[u16]>) -> String {
    let mut name = safe_id(track_id);
    if let Some(ext) = extension.filter(|e| !e.is_empty()) {
        name.push('.');
        name.extend(
            ext.iter()
                .filter_map(|&u| u8::try_from(u).ok().filter(u8::is_ascii_alphanumeric))
                .map(char::from),
        );
    }
    name
}

/// Whether `name` names a file directly in the folder: not empty, `.` or
/// `..`, and its own base name as `package:path` reads one on POSIX (no `/`,
/// or `/` alone, whose base name is itself).
pub fn valid_name(name: &str) -> bool {
    !matches!(name, "" | "." | "..") && (!name.contains('/') || name == "/")
}

/// The file `name` names in `dir`, when the name is valid.
pub fn file_in(dir: &Path, name: &str) -> Option<PathBuf> {
    valid_name(name).then(|| dir.join(name))
}

/// The path of `name` in `dir`, when it is a file there.
pub fn path_for(dir: &Path, name: &str) -> Option<PathBuf> {
    file_in(dir, name).filter(|p| p.is_file())
}

/// The size of `name` in `dir`, when it is a file there.
pub fn size_for(dir: &Path, name: &str) -> Option<u64> {
    let path = file_in(dir, name)?;
    fs::metadata(&path)
        .ok()
        .filter(|m| m.is_file())
        .map(|m| m.len())
}

/// Deletes `name` in `dir`. One already gone is no error: a clear or an
/// eviction deleting the same file alongside may have taken it.
pub fn delete(dir: &Path, name: &str) -> io::Result<()> {
    let Some(path) = file_in(dir, name) else {
        return Ok(());
    };
    match fs::remove_file(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        other => other,
    }
}

/// Deletes the leftovers in `dir` last changed before `cutoff`: every temp
/// file, and unless `temporary_only`, every file no record names
/// (`referenced`). Only the folder's own files, links not followed; best
/// effort, a file it can't take is left.
pub fn remove_abandoned(
    dir: &Path,
    referenced: &[String],
    temporary_only: bool,
    cutoff: SystemTime,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if !kind.is_file() {
            continue;
        }
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if !name.ends_with(TEMP_SUFFIX) && (temporary_only || referenced.iter().any(|r| *r == name))
        {
            continue;
        }
        let old = entry
            .metadata()
            .and_then(|m| m.modified())
            .is_ok_and(|modified| modified < cutoff);
        if old {
            let _ = fs::remove_file(entry.path());
        }
    }
}

/// How long a temp file nothing here writes stays untouched before
/// [remove_leftovers] takes it: another window of the app may be on it.
const LEFTOVER_AGE: Duration = Duration::from_secs(10 * 60);

/// Deletes the temp files in `dir` that no draft of this run is writing: what
/// a crash just before this launch left, or a discard that couldn't delete.
pub fn remove_leftovers(dir: &Path, now: SystemTime) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let cutoff = now.checked_sub(LEFTOVER_AGE).unwrap_or(UNIX_EPOCH);
    for entry in entries.flatten() {
        let path = entry.path();
        let leftover = entry.file_name().to_string_lossy().ends_with(TEMP_SUFFIX)
            && !being_written().contains(&path)
            && entry
                .metadata()
                .is_ok_and(|m| m.is_file() && m.modified().is_ok_and(|at| at < cutoff));
        if leftover {
            let _ = fs::remove_file(path);
        }
    }
}

/// The bytes the app may still write on the disk `dir` is on; none where the
/// system doesn't say. The folder is made on the first download, so its
/// parent answers until then.
pub fn free_bytes(dir: &Path) -> Option<u64> {
    dir.ancestors().find(|d| d.exists()).and_then(free_at)
}

#[cfg(unix)]
fn free_at(dir: &Path) -> Option<u64> {
    use std::os::unix::ffi::OsStrExt;

    let path = std::ffi::CString::new(dir.as_os_str().as_bytes()).ok()?;
    let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
    // SAFETY: `path` ends in NUL, and `stat` is only read once statvfs says
    // it filled it.
    let stat = unsafe {
        if libc::statvfs(path.as_ptr(), stat.as_mut_ptr()) != 0 {
            return None;
        }
        stat.assume_init()
    };
    // Their widths differ by platform.
    #[allow(clippy::useless_conversion, clippy::unnecessary_cast)]
    let (blocks, size) = (stat.f_bavail as u64, stat.f_frsize as u64);
    blocks.checked_mul(size)
}

#[cfg(not(unix))]
fn free_at(_: &Path) -> Option<u64> {
    None
}

/// What can go wrong writing a draft.
#[derive(Debug)]
pub enum DraftError {
    /// No longer being written: published or discarded.
    Settled,
    /// The disk refused, or the file isn't whole.
    Io {
        message: String,
        path: Option<PathBuf>,
        os_code: Option<i32>,
    },
}

impl From<io::Error> for DraftError {
    fn from(e: io::Error) -> Self {
        DraftError::Io {
            message: e.to_string(),
            path: None,
            os_code: e.raw_os_error(),
        }
    }
}

/// A disk that misbehaves, for tests: writes that keep only half their
/// bytes, a write that fails once `fail_after_writes` have gone through, a
/// flush that fails.
#[derive(Debug, Clone, Copy, Default)]
pub struct Faults {
    pub short_writes: bool,
    pub fail_after_writes: Option<u32>,
    pub fail_flush: bool,
}

const NO_SPACE: i32 = 28;
const OVER_QUOTA: i32 = 122;

/// Whether the OS error `code` says there is no room left to write.
pub fn is_full(code: i32) -> bool {
    matches!(code, NO_SPACE | OVER_QUOTA)
}

fn no_space() -> io::Error {
    io::Error::from_raw_os_error(NO_SPACE)
}

static OPEN_DRAFTS: AtomicUsize = AtomicUsize::new(0);
static SERIAL: AtomicU64 = AtomicU64::new(0);

/// The temp files this run's drafts write, for [remove_leftovers].
static BEING_WRITTEN: Mutex<BTreeSet<PathBuf>> = Mutex::new(BTreeSet::new());

fn being_written() -> MutexGuard<'static, BTreeSet<PathBuf>> {
    BEING_WRITTEN.lock().unwrap_or_else(PoisonError::into_inner)
}

/// How many drafts have their temp file open: for tests that a failure
/// doesn't leave one open.
pub fn open_drafts() -> usize {
    OPEN_DRAFTS.load(Ordering::SeqCst)
}

/// A track's file being written.
#[derive(Debug)]
pub struct Draft {
    dir: PathBuf,
    track_id: Vec<u16>,
    temp: PathBuf,
    file: Option<File>,
    length: u64,
    writes: u32,
    settled: bool,
    faults: Faults,
}

/// A name of its own for every draft (a download and a pre-cache of the
/// same track can be fetching at once), still ending in the temp suffix.
fn serial() -> String {
    let micros = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_micros());
    let n = SERIAL.fetch_add(1, Ordering::SeqCst);
    format!(
        "{}{}",
        radix36(micros),
        radix36(u128::from(n) + u128::from(std::process::id()))
    )
}

fn radix36(mut n: u128) -> String {
    const DIGITS: &[u8; 36] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let mut out = Vec::new();
    loop {
        out.push(DIGITS[usize::try_from(n % 36).unwrap_or(0)]);
        n /= 36;
        if n == 0 {
            break;
        }
    }
    out.reverse();
    String::from_utf8(out).unwrap_or_default()
}

impl Draft {
    /// A new temp file for `track_id` in `dir`, made when missing.
    pub fn create(dir: &Path, track_id: &[u16], faults: Faults) -> io::Result<Self> {
        fs::create_dir_all(dir)?;
        let temp = dir.join(format!("{}.{}{TEMP_SUFFIX}", safe_id(track_id), serial()));
        let file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&temp)?;
        being_written().insert(temp.clone());
        OPEN_DRAFTS.fetch_add(1, Ordering::SeqCst);
        Ok(Draft {
            dir: dir.to_path_buf(),
            track_id: track_id.to_vec(),
            temp,
            file: Some(file),
            length: 0,
            writes: 0,
            settled: false,
            faults,
        })
    }

    /// The bytes added so far.
    pub fn length(&self) -> u64 {
        self.length
    }

    /// Appends `chunk`.
    pub fn add(&mut self, chunk: &[u8]) -> Result<(), DraftError> {
        if self.settled {
            return Err(DraftError::Settled);
        }
        let Some(file) = self.file.as_mut() else {
            return Err(DraftError::Settled);
        };
        self.writes += 1;
        if self
            .faults
            .fail_after_writes
            .is_some_and(|n| self.writes > n)
        {
            return Err(no_space().into());
        }
        let kept = if self.faults.short_writes {
            chunk.len() / 2
        } else {
            chunk.len()
        };
        file.write_all(chunk.get(..kept).unwrap_or(chunk))?;
        self.length += u64::try_from(chunk.len()).unwrap_or(u64::MAX);
        Ok(())
    }

    fn close(&mut self) -> io::Result<()> {
        let Some(mut file) = self.file.take() else {
            return Ok(());
        };
        OPEN_DRAFTS.fetch_sub(1, Ordering::SeqCst);
        file.flush()?;
        if self.faults.fail_flush {
            return Err(no_space());
        }
        file.sync_all()
    }

    /// Makes the draft the track's file, named for its `extension`, once it
    /// is closed, not empty and holds every byte added; the name. Anything
    /// else discards it.
    pub fn publish(&mut self, extension: Option<&[u16]>) -> Result<String, DraftError> {
        if self.settled {
            return Err(DraftError::Settled);
        }
        let published = self.try_publish(extension);
        if published.is_err() {
            self.discard();
        }
        published
    }

    fn try_publish(&mut self, extension: Option<&[u16]>) -> Result<String, DraftError> {
        self.close()?;
        // An interrupted or truncated fetch can end with nothing: never a
        // file, which would pass for one, since playback only checks that a
        // file exists.
        if self.length == 0 {
            return Err(DraftError::Io {
                message: "Refusing to cache an empty download.".to_string(),
                path: None,
                os_code: None,
            });
        }
        // A short write (the disk filled up, say) is caught here rather than
        // renamed into the cache to fail later.
        let written = fs::metadata(&self.temp)?.len();
        if written != self.length {
            return Err(DraftError::Io {
                message: format!(
                    "Cached file is incomplete ({written}/{} bytes).",
                    self.length
                ),
                path: Some(self.temp.clone()),
                os_code: None,
            });
        }
        // Atomic within one folder: the player sees the whole file or none,
        // even if the process is killed here.
        let name = file_name_for(&self.track_id, extension);
        fs::rename(&self.temp, self.dir.join(&name))?;
        self.settled = true;
        being_written().remove(&self.temp);
        Ok(name)
    }

    /// Closes and deletes the temp file; safe to repeat, and a no-op once
    /// published. A temp it can't delete is left for the next sweep.
    pub fn discard(&mut self) {
        if self.settled {
            return;
        }
        self.settled = true;
        let _ = self.close();
        let _ = fs::remove_file(&self.temp);
        being_written().remove(&self.temp);
    }
}

impl Drop for Draft {
    fn drop(&mut self) {
        being_written().remove(&self.temp);
        if self.file.take().is_some() {
            OPEN_DRAFTS.fetch_sub(1, Ordering::SeqCst);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn u(s: &str) -> Vec<u16> {
        s.encode_utf16().collect()
    }

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("linthra_offline_{tag}_{}", serial()));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn names(dir: &Path) -> Vec<String> {
        let mut v: Vec<String> = fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        v.sort();
        v
    }

    #[test]
    fn names_never_leave_the_folder() {
        assert_eq!(
            file_name_for(&u("weird/../id x"), Some(&u("fl.ac"))),
            "weird____id_x.flac"
        );
        assert_eq!(file_name_for(&u("😀"), Some(&u("!!"))), "__.");
        assert_eq!(file_name_for(&u("t"), Some(&[])), "t");
        assert!(valid_name("/"));
        assert!(!valid_name("a/"));
        assert!(!valid_name(".."));
    }

    #[test]
    fn leftovers_go_and_drafts_being_written_stay() {
        let dir = temp_dir("leftovers");
        let old = SystemTime::now() - Duration::from_secs(3600);
        let aged = |name: &str| {
            let file = File::create(dir.join(name)).unwrap();
            file.set_modified(old).unwrap();
        };
        aged("crashed.1.part");
        aged("song.mp3");
        fs::write(dir.join("other_window.2.part"), b"x").unwrap();
        let mut draft = Draft::create(&dir, &u("t"), Faults::default()).unwrap();
        draft.add(b"abc").unwrap();
        let mine = draft.temp.file_name().unwrap().to_string_lossy();
        aged(&mine);

        remove_leftovers(&dir, SystemTime::now());
        assert_eq!(names(&dir), ["other_window.2.part", "song.mp3", &*mine]);

        // Dropped without being discarded, it is one too.
        let mine = mine.into_owned();
        drop(draft);
        aged(&mine);
        remove_leftovers(&dir, SystemTime::now());
        assert_eq!(names(&dir), ["other_window.2.part", "song.mp3"]);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn free_space_is_known_before_the_folder_is_made() {
        let dir = temp_dir("free");
        assert!(free_bytes(&dir).is_some());
        assert!(free_bytes(&dir.join("not/made/yet")).is_some());
        assert_eq!(free_at(&dir.join("missing")), None);
        fs::remove_dir_all(&dir).unwrap();
    }

    /// test/fixtures/offline_file_name_cases.txt: ids, extensions and names
    /// made of every kind of code unit (separators, dots, emoji, a lone
    /// surrogate, NUL), each with what the Dart file store made of it. Files
    /// already saved are found under these names.
    #[test]
    fn every_recorded_name_is_the_same() {
        use crate::subsonic::json::{self, Value};

        const CASES: &str = include_str!("../../../test/fixtures/offline_file_name_cases.txt");
        let units = |v: Option<&Value>| match v {
            Some(Value::Array(units)) => Some(
                units
                    .iter()
                    .map(|unit| match unit {
                        Value::Int(n) => *n as u16,
                        other => panic!("not a code unit: {other:?}"),
                    })
                    .collect::<Vec<u16>>(),
            ),
            _ => None,
        };
        let mut count = 0;
        for line in CASES.lines() {
            let case = json::parse(line).expect(line);
            let id = units(case.get("id")).expect(line);
            let ext = units(case.get("ext"));
            let file = Value::String(file_name_for(&id, ext.as_deref()));
            assert_eq!(Some(&file), case.get("file"), "{line}");
            let name = String::from_utf16_lossy(&units(case.get("name")).expect(line));
            let valid = Value::Bool(valid_name(&name));
            assert_eq!(Some(&valid), case.get("valid"), "{line}");
            count += 1;
        }
        assert_eq!(count, 1500);
    }

    #[test]
    fn a_whole_draft_is_published_and_nothing_else_is() {
        let dir = temp_dir("publish");
        let mut d = Draft::create(&dir, &u("t1"), Faults::default()).unwrap();
        d.add(&[1, 2, 3]).unwrap();
        assert_eq!(d.publish(Some(&u("mp3"))).unwrap(), "t1.mp3");
        assert_eq!(names(&dir), vec!["t1.mp3"]);
        assert!(matches!(d.add(&[4]), Err(DraftError::Settled)));

        let mut empty = Draft::create(&dir, &u("t2"), Faults::default()).unwrap();
        assert!(matches!(empty.publish(None), Err(DraftError::Io { .. })));
        let mut short = Draft::create(
            &dir,
            &u("t3"),
            Faults {
                short_writes: true,
                ..Faults::default()
            },
        )
        .unwrap();
        short.add(&[1, 2, 3, 4]).unwrap();
        let Err(DraftError::Io { message, .. }) = short.publish(None) else {
            panic!("a short write was published");
        };
        assert!(message.contains("incomplete"));
        let mut full = Draft::create(
            &dir,
            &u("t4"),
            Faults {
                fail_after_writes: Some(1),
                ..Faults::default()
            },
        )
        .unwrap();
        full.add(&[1]).unwrap();
        assert!(matches!(
            full.add(&[2]),
            Err(DraftError::Io {
                os_code: Some(28),
                ..
            })
        ));
        full.discard();
        assert_eq!(names(&dir), vec!["t1.mp3"]);
        fs::remove_dir_all(dir).unwrap();
    }
}
