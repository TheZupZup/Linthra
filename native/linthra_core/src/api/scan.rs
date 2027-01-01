//! The local scan, for Dart: `NativeAudioFileScanner`
//! (lib/core/sources/local/native_audio_file_scanner.dart),
//! `NativeLocalFileStatReader` (lib/core/sources/local/native_file_reads.dart)
//! and `LocalMusicSource` (lib/core/sources/local/local_music_source.dart)
//! call these.

use std::sync::Arc;
use std::time::Duration;

use crate::scan::files::{self, Files, SystemFiles};
use crate::scan::listing;
use crate::scan::walk::{walk, Fault, Lister, SystemLister, Walk, WalkFailure};
use crate::scan::{availability, folders, merge, roots};
use flutter_rust_bridge::frb;

/// What walking a folder found, or why it couldn't.
pub struct FolderWalk {
    /// Every file found, in walk order (`listFiles`' answer).
    pub paths: Vec<String>,
    /// Subfolders that couldn't be listed and were skipped.
    pub unreadable: Vec<String>,
    /// Entries whose name isn't UTF-8 and names nothing as text.
    pub unopenable: Vec<String>,
    /// Set when the walk failed; then the lists above mean nothing.
    pub failure: Option<WalkFault>,
}

/// Why a walk failed, for Dart to classify into a `LocalRootFault`.
pub struct WalkFault {
    /// The folder went away (or stopped answering) during the walk, rather
    /// than failing to open at all.
    pub interrupted: bool,
    /// It stopped answering for the whole stall limit.
    pub stalled: bool,
    /// The errno, when the system gave one.
    pub errno: Option<i32>,
}

/// Walks `folder` for `NativeAudioFileScanner.listFiles` (see
/// `scan::walk`), waiting at most `stall_limit_ms` for each next entry.
///
/// A panic in the walk reads as a folder that stopped answering: Dart then
/// reports it unavailable and keeps every track it already has, as for a NAS
/// that dropped, rather than taking an empty or partial list for the truth.
pub async fn walk_folder(folder: String, stall_limit_ms: u32) -> FolderWalk {
    let limit = Duration::from_millis(stall_limit_ms as u64);
    walk_folder_with(&folder, limit, Arc::new(SystemLister))
}

fn walk_folder_with(folder: &str, limit: Duration, lister: Arc<dyn Lister>) -> FolderWalk {
    crate::ffi::fail_safe(
        || folder_walk(walk(folder, limit, lister)),
        || failed_walk(false, Fault::Stalled),
    )
}

fn folder_walk(walked: Result<Walk, WalkFailure>) -> FolderWalk {
    match walked {
        Ok(found) => FolderWalk {
            paths: found.paths,
            unreadable: found.unreadable,
            unopenable: found.unopenable,
            failure: None,
        },
        Err(WalkFailure::Root(fault)) => failed_walk(false, fault),
        Err(WalkFailure::Interrupted(fault)) => failed_walk(true, fault),
    }
}

fn failed_walk(interrupted: bool, fault: Fault) -> FolderWalk {
    let (stalled, errno) = match fault {
        Fault::Stalled => (true, None),
        Fault::Io(errno) => (false, errno),
    };
    FolderWalk {
        paths: Vec::new(),
        unreadable: Vec::new(),
        unopenable: Vec::new(),
        failure: Some(WalkFault {
            interrupted,
            stalled,
            errno,
        }),
    }
}

/// A file's size and last-modified time (`LocalFileStamp`).
pub struct FileStamp {
    pub size_bytes: i64,
    pub modified_at_ms: i64,
}

/// The stamp of the file at `path`, or `None` when it isn't a file, can't be
/// stat'ed, or the `stat` takes longer than `stall_limit_ms`. A panic reads
/// as a `stat` that failed: the scan then asks [`is_file_gone`] before it
/// drops anything.
pub async fn stamp_file(path: String, stall_limit_ms: u32) -> Option<FileStamp> {
    let limit = Duration::from_millis(stall_limit_ms as u64);
    stamp_file_with(Arc::new(SystemFiles), &path, limit)
}

fn stamp_file_with(files: Arc<dyn Files>, path: &str, limit: Duration) -> Option<FileStamp> {
    crate::ffi::fail_safe(|| files::stamp(files, path, limit).map(file_stamp), || None)
}

/// [`stamp_file`] for each of `paths`, in order, in one call. A `stat` that
/// takes longer than `stall_limit_ms` ends the list, with `None` for its
/// path; the caller asks for the rest one by one. A panic answers an empty
/// list, so the caller asks for every path one by one.
pub async fn stamp_files(paths: Vec<String>, stall_limit_ms: u32) -> Vec<Option<FileStamp>> {
    let limit = Duration::from_millis(stall_limit_ms as u64);
    stamp_files_with(Arc::new(SystemFiles), paths, limit)
}

fn stamp_files_with(
    files: Arc<dyn Files>,
    paths: Vec<String>,
    limit: Duration,
) -> Vec<Option<FileStamp>> {
    crate::ffi::fail_safe(
        || {
            files::stamps(files, paths, limit)
                .into_iter()
                .map(|stamp| stamp.map(file_stamp))
                .collect()
        },
        Vec::new,
    )
}

fn file_stamp(stamp: files::Stamp) -> FileStamp {
    FileStamp {
        size_bytes: stamp.size,
        modified_at_ms: stamp.modified_ms,
    }
}

/// Whether `path`, inside the selected folder `root`, is gone: the nearest
/// folder on the way up to `root` that can be listed answers without it.
/// A panic answers not gone: a track is never dropped on a guess.
pub async fn is_file_gone(path: String, root: String, stall_limit_ms: u32) -> bool {
    let limit = Duration::from_millis(stall_limit_ms as u64);
    is_file_gone_with(Arc::new(SystemFiles), &path, &root, limit)
}

fn is_file_gone_with(files: Arc<dyn Files>, path: &str, root: &str, limit: Duration) -> bool {
    crate::ffi::fail_safe(|| files::is_gone(files, path, root, limit), || false)
}

/// One track a CUE sheet cuts from a listed audio file.
pub struct SheetCut {
    /// The audio file, as an index into the audio paths given.
    pub audio: u32,
    /// The sheet, as an index into the sheet paths given.
    pub sheet: u32,
    /// The key the catalog may already hold the track under
    /// (`CueTrackUri.forTrack` of the audio path as listed).
    pub uri: String,
    pub number: i64,
    /// The sheet's FILE, joined to its folder and normalized.
    pub file: String,
    pub start_ms: i64,
    pub end_ms: Option<i64>,
    pub title: Option<String>,
    pub performer: Option<String>,
    pub album: Option<String>,
    pub album_performer: Option<String>,
}

/// Reads each of `sheets` (waiting at most `stall_limit_ms` for each) and
/// gives the tracks they cut from `audio`, for `LocalMusicSource._scanFiles`
/// (see `scan::listing::cuts`). A sheet that can't be read cuts nothing, and
/// so does every sheet if the rule panics: the audio then stays listed on
/// its own, never dropped.
pub async fn cut_by_sheets(
    audio: Vec<String>,
    sheets: Vec<String>,
    stall_limit_ms: u32,
) -> Vec<SheetCut> {
    let limit = Duration::from_millis(stall_limit_ms as u64);
    let audio: Vec<&str> = audio.iter().map(String::as_str).collect();
    let sheets: Vec<&str> = sheets.iter().map(String::as_str).collect();
    crate::ffi::fail_safe(
        || listing::read_and_cut(Arc::new(SystemFiles), &audio, &sheets, limit),
        Vec::new,
    )
    .into_iter()
    .map(|cut| SheetCut {
        audio: cut.audio as u32,
        sheet: cut.sheet as u32,
        uri: cut.uri,
        number: cut.track.track.number,
        file: cut.track.track.file,
        start_ms: cut.track.track.start_ms,
        end_ms: cut.track.end_ms,
        title: cut.track.track.title,
        performer: cut.track.track.performer,
        album: cut.track.track.album,
        album_performer: cut.track.track.album_performer,
    })
    .collect()
}

/// The working directory a relative folder is read against, as
/// `package:path`'s `current`.
fn cwd() -> String {
    std::env::current_dir()
        .ok()
        .and_then(|d| d.to_str().map(str::to_owned))
        .unwrap_or_else(|| "/".to_owned())
}

/// How a selected folder is addressed (`FolderLocation.parse`).
pub enum FolderKind {
    FilesystemPath,
    ContentUri,
    AndroidMediaStore,
}

/// `FolderLocation.parse(raw).kind`. A panic reads the sentinel and any
/// `content:` prefix, and takes the rest for a path.
#[frb(sync)]
pub fn folder_kind(raw: String) -> FolderKind {
    let kind = crate::ffi::fail_safe(
        || roots::kind(&raw),
        || {
            if raw == roots::MEDIA_STORE {
                roots::Kind::AndroidMediaStore
            } else if raw
                .get(..8)
                .is_some_and(|p| p.eq_ignore_ascii_case("content:"))
            {
                roots::Kind::ContentUri
            } else {
                roots::Kind::FilesystemPath
            }
        },
    );
    match kind {
        roots::Kind::FilesystemPath => FolderKind::FilesystemPath,
        roots::Kind::ContentUri => FolderKind::ContentUri,
        roots::Kind::AndroidMediaStore => FolderKind::AndroidMediaStore,
    }
}

/// `LocalMusicRoots.canonicalize`. A panic only trims.
#[frb(sync)]
pub fn local_root_canonicalize(root: String) -> String {
    crate::ffi::fail_safe(
        || roots::canonicalize(&root),
        || crate::dart_str::trim(&root).to_owned(),
    )
}

/// `LocalMusicRoots.normalize`. A panic keeps every distinct folder as
/// given, trimmed: one walked twice costs time, not music.
#[frb(sync)]
pub fn local_roots_normalize(roots: Vec<String>) -> Vec<String> {
    crate::ffi::fail_safe(
        || roots::normalize(&roots, &cwd()),
        || {
            let mut kept: Vec<String> = Vec::new();
            for root in &roots {
                let root = crate::dart_str::trim(root);
                if !root.is_empty() && !kept.iter().any(|k| k == root) {
                    kept.push(root.to_owned());
                }
            }
            kept
        },
    )
}

/// `LocalMusicRoots.isCoveredBy`. A panic says it isn't, so the folder is
/// added as asked.
#[frb(sync)]
pub fn local_root_is_covered_by(root: String, roots: Vec<String>) -> bool {
    crate::ffi::fail_safe(|| roots::is_covered_by(&root, &roots, &cwd()), || false)
}

/// `LocalMusicRoots.ownerOf`: the folder of `roots` that `uri` was scanned
/// from. A panic names none, which keeps whatever asked about it.
#[frb(sync)]
pub fn local_root_owner_of(uri: String, roots: Vec<String>) -> Option<String> {
    crate::ffi::fail_safe(|| roots::owner_of(&uri, &roots, &cwd()), || None)
}

/// The positions in `uris` of the catalog's tracks that go when the user
/// removes `folder` and keeps `remaining`: the ones `folder` owns that no
/// folder left does. A panic removes nothing.
#[frb(sync)]
pub fn local_tracks_removed_with(
    folder: String,
    remaining: Vec<String>,
    uris: Vec<String>,
) -> Vec<u32> {
    crate::ffi::fail_safe(
        || {
            let cwd = cwd();
            let still = roots::normalize(&remaining, &cwd);
            uris.iter()
                .enumerate()
                .filter(|(_, uri)| {
                    roots::owns(&folder, uri, &cwd) && roots::owner_of(uri, &still, &cwd).is_none()
                })
                .map(|(i, _)| i as u32)
                .collect()
        },
        Vec::new,
    )
}

/// What scanning one folder gave, for [merge_local_scan].
pub struct ScannedRoot {
    /// The scan threw; the other fields mean nothing.
    pub failed: bool,
    /// Every track's uri, in scan order.
    pub uris: Vec<String>,
    /// `LocalScan.vanished`.
    pub vanished: Vec<String>,
    /// `LocalScan.unreadableDirectories`.
    pub unreadable: Vec<String>,
    /// `LocalScan.hasUnlocatedReadFailures`.
    pub unlocated: bool,
    /// `LocalScan.foundNoFiles`.
    pub found_no_files: bool,
}

/// What became of one folder in the merge.
pub enum LocalRootStatus {
    Read,
    Failed,
    /// Read, but empty where the library has music: an unmounted drive.
    Empty,
}

pub struct LocalRootMerge {
    pub status: LocalRootStatus,
    pub imported: u32,
    pub carried_over: u32,
}

/// The merged catalog, as positions: row `i` is the scanned track
/// `entry_index[i]` of folder `entry_root[i]`, or the previous catalog's
/// track `entry_index[i]` when `entry_root[i]` is -1.
pub struct LocalScanMerge {
    pub entry_root: Vec<i32>,
    pub entry_index: Vec<u32>,
    pub roots: Vec<LocalRootMerge>,
    pub retention_unavailable: bool,
    /// Rows (positions in the entries) kept for files not seen at their own
    /// path in a folder that was read.
    pub unseen: Vec<u32>,
    /// Rows whose uri the previous catalog didn't have; only when `unseen`
    /// isn't empty.
    pub appeared: Vec<u32>,
    pub seen: Vec<String>,
    /// Previous tracks under a folder that was read.
    pub refreshed_previous: Vec<u32>,
}

/// `LocalLibraryScanner.scan`'s merge (see `scan::merge`): `roots`
/// normalized, one scan each. A panic writes nothing: every folder reads
/// as unread and the catalog is left as it is.
#[frb(sync)]
pub fn merge_local_scan(
    roots: Vec<String>,
    scans: Vec<ScannedRoot>,
    previous: Option<Vec<String>>,
    accept_empty: Vec<String>,
) -> LocalScanMerge {
    let count = roots.len();
    let merged = crate::ffi::fail_safe(
        || {
            let scans: Vec<merge::RootScan> = scans
                .iter()
                .map(|s| {
                    if s.failed {
                        merge::RootScan::Failed
                    } else {
                        merge::RootScan::Read {
                            tracks: s.uris.iter().map(String::as_str).collect(),
                            vanished: s.vanished.iter().map(String::as_str).collect(),
                            unreadable: s.unreadable.iter().map(String::as_str).collect(),
                            unlocated: s.unlocated,
                            found_no_files: s.found_no_files,
                        }
                    }
                })
                .collect();
            let previous: Option<Vec<&str>> = previous
                .as_ref()
                .map(|p| p.iter().map(String::as_str).collect());
            merge::merge(&roots, &scans, previous.as_deref(), &accept_empty, &cwd())
        },
        || merge::Merge::unwritable(count),
    );
    let positions = |v: Vec<usize>| v.into_iter().map(|p| p as u32).collect();
    LocalScanMerge {
        entry_root: merged
            .entries
            .iter()
            .map(|e| match *e {
                merge::Entry::Scanned { root, .. } => root as i32,
                merge::Entry::Previous { .. } => -1,
            })
            .collect(),
        entry_index: merged
            .entries
            .iter()
            .map(|e| match *e {
                merge::Entry::Scanned { index, .. } | merge::Entry::Previous { index } => {
                    index as u32
                }
            })
            .collect(),
        roots: merged
            .roots
            .iter()
            .map(|r| LocalRootMerge {
                status: match r.status {
                    merge::RootStatus::Read => LocalRootStatus::Read,
                    merge::RootStatus::Failed => LocalRootStatus::Failed,
                    merge::RootStatus::Empty => LocalRootStatus::Empty,
                },
                imported: r.imported as u32,
                carried_over: r.carried_over as u32,
            })
            .collect(),
        retention_unavailable: merged.retention_unavailable,
        unseen: positions(merged.unseen),
        appeared: positions(merged.appeared),
        seen: merged.seen,
        refreshed_previous: positions(merged.refreshed_previous),
    }
}

/// The tags a local track's identity is made of (`local_reconcile::identity`),
/// lower-cased by Dart.
pub struct LocalTrackTags {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: String,
    pub album_id: String,
    pub duration_micros: i64,
    pub track_number: Option<i64>,
}

/// Of the `unseen` rows, the ones whose identity turned up at a path new to
/// the catalog (`appeared`): a file moved while the walk ran, whose old row
/// goes once its old path is shown to be gone. Positions in `unseen`. A
/// panic drops nothing.
#[frb(sync)]
pub fn local_scan_moved_away(
    unseen: Vec<LocalTrackTags>,
    appeared: Vec<LocalTrackTags>,
) -> Vec<u32> {
    crate::ffi::fail_safe(
        || {
            let ids = |tracks: &[LocalTrackTags]| -> Vec<Option<String>> {
                tracks
                    .iter()
                    .map(|t| {
                        crate::local_reconcile::identity(&crate::local_reconcile::ReconcileTrack {
                            uri: "",
                            title: &t.title,
                            artist: &t.artist,
                            album: &t.album,
                            album_artist: &t.album_artist,
                            album_id: &t.album_id,
                            duration_micros: t.duration_micros,
                            track_number: t.track_number,
                        })
                    })
                    .collect()
            };
            merge::moved_away(&ids(&unseen), &ids(&appeared))
                .into_iter()
                .map(|i| i as u32)
                .collect()
        },
        Vec::new,
    )
}

/// A folder of the local library. The id is only for [open_local_folder].
pub struct LocalFolder {
    pub id: String,
    pub name: String,
}

/// The folders right under one, and the positions of its songs in the `uris`
/// that were asked about.
pub struct LocalFolderLevel {
    pub folders: Vec<LocalFolder>,
    pub songs: Vec<u32>,
}

/// Opens a selected music folder, or one found under it. A panic finds
/// nothing in it.
pub fn open_local_folder(folder: String, uris: Vec<String>) -> LocalFolderLevel {
    let level = crate::ffi::fail_safe(|| folders::open(&folder, &uris), folders::Level::default);
    LocalFolderLevel {
        folders: level
            .folders
            .into_iter()
            .map(|folder| LocalFolder {
                id: folder.id,
                name: folder.name,
            })
            .collect(),
        songs: level.songs,
    }
}

/// What a selected music folder is called.
#[frb(sync)]
pub fn local_folder_name(root: String) -> String {
    crate::ffi::fail_safe(|| folders::name(&root), || root.clone())
}

#[cfg(test)]
mod tests {
    //! Fault injection: storage whose every call panics, standing in for a
    //! bounds check a parser missed. The scan must get an answer that loses
    //! nothing, never an unwound panic.

    use std::io;

    use super::*;
    use crate::scan::files::Meta;
    use crate::scan::walk::RawEntry;

    const LIMIT: Duration = Duration::from_secs(5);

    struct Broken;

    impl Lister for Broken {
        fn list(&self, _: &str, _: &mut dyn FnMut(io::Result<RawEntry>) -> bool) -> io::Result<()> {
            panic!("injected: list");
        }
        fn exists(&self, _: &str) -> io::Result<bool> {
            panic!("injected: exists");
        }
    }

    impl Files for Broken {
        fn stat(&self, _: &str) -> io::Result<Meta> {
            panic!("injected: stat");
        }
        fn names(&self, _: &str, _: &mut dyn FnMut(io::Result<Vec<u8>>) -> bool) -> io::Result<()> {
            panic!("injected: names");
        }
        fn read(&self, _: &str) -> io::Result<Vec<u8>> {
            panic!("injected: read");
        }
    }

    #[test]
    fn a_walk_that_panics_reads_as_a_folder_that_stopped_answering() {
        let walked = walk_folder_with("/music", LIMIT, Arc::new(Broken));
        assert!(walked.paths.is_empty());
        let failure = walked.failure.expect("a failure, not an empty folder");
        assert!(failure.stalled);
        assert!(!failure.interrupted);
        assert_eq!(failure.errno, None);
    }

    #[test]
    fn a_stamp_that_panics_reads_as_a_failed_stat() {
        assert!(stamp_file_with(Arc::new(Broken), "/music/a.flac", LIMIT).is_none());
    }

    #[test]
    fn stamps_that_panic_end_the_batch_and_claim_nothing() {
        // The batch ends early, so the caller asks for the rest one by one.
        let paths = vec!["/music/a.flac".to_owned(), "/music/b.flac".to_owned()];
        let stamped = stamp_files_with(Arc::new(Broken), paths, LIMIT);
        assert!(stamped.len() < 2);
        assert!(stamped.iter().all(Option::is_none));
    }

    #[test]
    fn a_gone_check_that_panics_never_drops_the_track() {
        assert!(!is_file_gone_with(
            Arc::new(Broken),
            "/music/a.flac",
            "/music",
            LIMIT
        ));
    }

    #[test]
    fn the_scan_keeps_working_after_a_panic() {
        // The workers a panic took down must not wedge the next call.
        let _ = walk_folder_with("/music", LIMIT, Arc::new(Broken));
        let dir = std::env::temp_dir().join(format!("linthra-rail-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("a.flac"), b"x").unwrap();
        let walked = walk_folder_with(dir.to_str().unwrap(), LIMIT, Arc::new(SystemLister));
        std::fs::remove_dir_all(&dir).unwrap();
        assert!(walked.failure.is_none());
        assert_eq!(walked.paths.len(), 1);
        let stamped = stamp_files_with(Arc::new(SystemFiles), vec!["/nonexistent".into()], LIMIT);
        assert_eq!(stamped.len(), 1);
    }
}

/// `LocalRootFault`, in the Dart enum's order.
#[derive(Clone, Copy)]
pub enum LocalRootFaultKind {
    Missing,
    PermissionDenied,
    Unavailable,
    Unknown,
    Empty,
}

/// `LocalRootAvailability`, in the Dart enum's order.
#[derive(Clone, Copy)]
pub enum LocalRootAvailabilityKind {
    Checking,
    Available,
    Unavailable,
}

impl From<availability::Fault> for LocalRootFaultKind {
    fn from(f: availability::Fault) -> Self {
        match f {
            availability::Fault::Missing => LocalRootFaultKind::Missing,
            availability::Fault::PermissionDenied => LocalRootFaultKind::PermissionDenied,
            availability::Fault::Unavailable => LocalRootFaultKind::Unavailable,
            availability::Fault::Unknown => LocalRootFaultKind::Unknown,
            availability::Fault::Empty => LocalRootFaultKind::Empty,
        }
    }
}

impl From<LocalRootFaultKind> for availability::Fault {
    fn from(f: LocalRootFaultKind) -> Self {
        match f {
            LocalRootFaultKind::Missing => availability::Fault::Missing,
            LocalRootFaultKind::PermissionDenied => availability::Fault::PermissionDenied,
            LocalRootFaultKind::Unavailable => availability::Fault::Unavailable,
            LocalRootFaultKind::Unknown => availability::Fault::Unknown,
            LocalRootFaultKind::Empty => availability::Fault::Empty,
        }
    }
}

impl From<availability::Availability> for LocalRootAvailabilityKind {
    fn from(a: availability::Availability) -> Self {
        match a {
            availability::Availability::Checking => LocalRootAvailabilityKind::Checking,
            availability::Availability::Available => LocalRootAvailabilityKind::Available,
            availability::Availability::Unavailable => LocalRootAvailabilityKind::Unavailable,
        }
    }
}

impl From<LocalRootAvailabilityKind> for availability::Availability {
    fn from(a: LocalRootAvailabilityKind) -> Self {
        match a {
            LocalRootAvailabilityKind::Checking => availability::Availability::Checking,
            LocalRootAvailabilityKind::Available => availability::Availability::Available,
            LocalRootAvailabilityKind::Unavailable => availability::Availability::Unavailable,
        }
    }
}

/// `classifyErrno`. A panic can't name the failure: unknown.
#[frb(sync)]
pub fn local_root_classify_errno(code: Option<i64>) -> LocalRootFaultKind {
    crate::ffi::fail_safe(
        || availability::classify_errno(code),
        || availability::Fault::Unknown,
    )
    .into()
}

/// What a settled answer makes a folder. A panic reads the fault alone.
#[frb(sync)]
pub fn local_root_settled(fault: Option<LocalRootFaultKind>) -> LocalRootAvailabilityKind {
    let fault = fault.map(availability::Fault::from);
    crate::ffi::fail_safe(
        || availability::settled(fault),
        || {
            if fault.is_none() {
                availability::Availability::Available
            } else {
                availability::Availability::Unavailable
            }
        },
    )
    .into()
}

/// What one probe answer does to a tracked folder.
pub struct LocalRootProbeStep {
    pub fault: Option<LocalRootFaultKind>,
    pub returned: bool,
}

/// One probe answer for a folder that was `before_availability` (none when
/// it is no longer tracked) with `before_fault`. A panic takes the reading
/// as it is and announces no return: a rescan nobody asked for is the
/// costlier mistake.
#[frb(sync)]
pub fn local_root_probe_step(
    before_availability: Option<LocalRootAvailabilityKind>,
    before_fault: Option<LocalRootFaultKind>,
    reading: Option<LocalRootFaultKind>,
    holds_nothing: bool,
) -> LocalRootProbeStep {
    let reading = reading.map(availability::Fault::from);
    let before = before_availability.map(|a| (a.into(), before_fault.map(Into::into)));
    let step = crate::ffi::fail_safe(
        || availability::probe_step(before, reading, holds_nothing),
        || availability::ProbeStep {
            fault: reading,
            returned: false,
        },
    );
    LocalRootProbeStep {
        fault: step.fault.map(Into::into),
        returned: step.returned,
    }
}

/// Whether a probe also asks if the folder holds any files. A panic doesn't
/// ask, so nothing is walked.
#[frb(sync)]
pub fn local_root_asks_holds_nothing(fault: Option<LocalRootFaultKind>) -> bool {
    crate::ffi::fail_safe(
        || availability::asks_holds_nothing(fault.map(Into::into)),
        || false,
    )
}

/// What tracking a selection means.
pub struct LocalRootSyncPlan {
    pub wanted: Vec<String>,
    pub fresh: Vec<String>,
}

/// `syncRoots`'s plan for `selection`, given the folders `tracked` now. A
/// panic keeps what is tracked and probes nothing new: no folder is
/// dropped on a guess.
#[frb(sync)]
pub fn local_roots_sync_plan(tracked: Vec<String>, selection: Vec<String>) -> LocalRootSyncPlan {
    let plan = crate::ffi::fail_safe(
        || availability::sync_plan(&tracked, &selection, &cwd()),
        || availability::SyncPlan {
            wanted: tracked.clone(),
            fresh: Vec::new(),
        },
    );
    LocalRootSyncPlan {
        wanted: plan.wanted,
        fresh: plan.fresh,
    }
}

/// Whether the return-trip poll runs. A panic doesn't poll: the app coming
/// back on screen and Retry still re-probe.
#[frb(sync)]
pub fn local_roots_should_poll(
    enabled: bool,
    interval_micros: Option<i64>,
    any_unavailable: bool,
) -> bool {
    crate::ffi::fail_safe(
        || availability::should_poll(enabled, interval_micros, any_unavailable),
        || false,
    )
}
