//! The offline audio files, for `FileSystemOfflineFileStore`
//! (lib/data/repositories/): see `offline_files`. Dart picks the folder
//! and keeps track of what it asked; the files are read and written here.
//!
//! A panic reads as the disk refusing: the download fails, as on any write
//! error, and the app goes on.

use std::path::Path;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::offline_files::{self, Draft, DraftError, Faults};

pub enum OfflineFileErrorKind {
    /// No longer being written.
    Settled,
    /// The disk is full.
    NoSpace,
    /// The disk refused, or the file isn't whole.
    Io,
}

/// Why a file operation failed: Dart's `FileSystemException` (with the OS
/// error code when there is one) or, for a draft no longer being written,
/// its `StateError`.
pub struct OfflineFileError {
    pub kind: OfflineFileErrorKind,
    pub message: String,
    pub path: Option<String>,
    pub os_code: Option<i32>,
}

impl From<DraftError> for OfflineFileError {
    fn from(e: DraftError) -> Self {
        match e {
            DraftError::Settled => OfflineFileError {
                kind: OfflineFileErrorKind::Settled,
                message: "This cache file is no longer being written.".to_string(),
                path: None,
                os_code: None,
            },
            DraftError::Io {
                message,
                path,
                os_code,
            } => OfflineFileError {
                kind: match os_code {
                    Some(code) if offline_files::is_full(code) => OfflineFileErrorKind::NoSpace,
                    _ => OfflineFileErrorKind::Io,
                },
                message,
                path: path.map(|p| p.to_string_lossy().into_owned()),
                os_code,
            },
        }
    }
}

impl From<std::io::Error> for OfflineFileError {
    fn from(e: std::io::Error) -> Self {
        DraftError::from(e).into()
    }
}

fn panicked() -> OfflineFileError {
    OfflineFileError {
        kind: OfflineFileErrorKind::Io,
        message: "The file could not be written.".to_string(),
        path: None,
        os_code: None,
    }
}

/// A disk that misbehaves, for tests (see `offline_files::Faults`).
pub struct OfflineFaults {
    pub short_writes: bool,
    pub fail_after_writes: Option<u32>,
    pub fail_flush: bool,
}

/// A track's file being written (see `offline_files::Draft`).
#[frb(opaque)]
pub struct OfflineDraft {
    draft: Draft,
}

impl OfflineDraft {
    /// The bytes added so far.
    #[frb(sync)]
    pub fn length(&self) -> i64 {
        i64::try_from(self.draft.length()).unwrap_or(i64::MAX)
    }

    pub fn add(&mut self, chunk: Vec<u8>) -> Result<(), OfflineFileError> {
        let draft = &mut self.draft;
        fail_safe(
            || draft.add(&chunk).map_err(OfflineFileError::from),
            || Err(panicked()),
        )
    }

    /// The published file's name.
    pub fn publish(&mut self, extension: Option<Vec<u16>>) -> Result<String, OfflineFileError> {
        let draft = &mut self.draft;
        fail_safe(
            || {
                draft
                    .publish(extension.as_deref())
                    .map_err(OfflineFileError::from)
            },
            || Err(panicked()),
        )
    }

    pub fn discard(&mut self) {
        let draft = &mut self.draft;
        fail_safe(|| draft.discard(), || ());
    }
}

/// A new temp file for `track_id` in `dir`.
pub fn create_offline_draft(
    dir: String,
    track_id: Vec<u16>,
    faults: Option<OfflineFaults>,
) -> Result<OfflineDraft, OfflineFileError> {
    let faults = faults.map_or_else(Faults::default, |f| Faults {
        short_writes: f.short_writes,
        fail_after_writes: f.fail_after_writes,
        fail_flush: f.fail_flush,
    });
    fail_safe(
        || {
            Draft::create(Path::new(&dir), &track_id, faults)
                .map(|draft| OfflineDraft { draft })
                .map_err(OfflineFileError::from)
        },
        || Err(panicked()),
    )
}

/// The path of `name` in `dir`, when it is a file there.
pub fn offline_file_path(dir: String, name: String) -> Option<String> {
    fail_safe(
        || {
            offline_files::path_for(Path::new(&dir), &name)
                .map(|p| p.to_string_lossy().into_owned())
        },
        || None,
    )
}

/// The size of `name` in `dir`, when it is a file there.
pub fn offline_file_size(dir: String, name: String) -> Option<i64> {
    fail_safe(
        || {
            offline_files::size_for(Path::new(&dir), &name)
                .map(|n| i64::try_from(n).unwrap_or(i64::MAX))
        },
        || None,
    )
}

/// Deletes `name` in `dir`; one already gone is no error.
pub fn delete_offline_file(dir: String, name: String) -> Result<(), OfflineFileError> {
    fail_safe(
        || offline_files::delete(Path::new(&dir), &name).map_err(OfflineFileError::from),
        || Err(panicked()),
    )
}

/// Deletes the leftovers in `dir` last changed before `cutoff_micros` (see
/// `offline_files::remove_abandoned`). Best effort.
pub fn remove_abandoned_offline_files(
    dir: String,
    referenced: Vec<String>,
    temporary_only: bool,
    cutoff_micros: i64,
) {
    let cutoff = UNIX_EPOCH + Duration::from_micros(u64::try_from(cutoff_micros).unwrap_or(0));
    fail_safe(
        || offline_files::remove_abandoned(Path::new(&dir), &referenced, temporary_only, cutoff),
        || (),
    );
}

/// Deletes the temp files in `dir` nothing writes any more. Best effort.
pub fn remove_offline_leftovers(dir: String) {
    fail_safe(
        || offline_files::remove_leftovers(Path::new(&dir), SystemTime::now()),
        || (),
    );
}

/// The bytes free on the disk `dir` is on, none where that isn't known.
pub fn offline_free_bytes(dir: String) -> Option<i64> {
    fail_safe(
        || offline_files::free_bytes(Path::new(&dir)).map(|n| i64::try_from(n).unwrap_or(i64::MAX)),
        || None,
    )
}

/// How many drafts have their temp file open, for tests.
#[frb(sync)]
pub fn open_offline_drafts() -> i64 {
    i64::try_from(offline_files::open_drafts()).unwrap_or(i64::MAX)
}
