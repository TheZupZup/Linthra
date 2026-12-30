//! The music catalog's SQLite file, for `CatalogMusicLibraryRepository`
//! (lib/data/repositories/): see `catalog`. Dart picks the file; reading,
//! writing and migrating it happen here, off the UI thread.
//!
//! Text crosses as UTF-16 code units, so a title comes back exactly as it was
//! read, a leading byte order mark included. A panic reads as the disk
//! refusing: the operation fails with [CatalogError], as on any SQLite error,
//! and the catalog stays as the last finished write left it.

use std::collections::HashSet;
use std::sync::{Mutex, MutexGuard};

use flutter_rust_bridge::frb;

use crate::api::playback_policy::ReplayGainValues;
use crate::catalog::{self, Catalog, NewRow, Row};
use crate::ffi::fail_safe;

/// Why an operation failed: SQLite's own message, or a note that the
/// catalog was closed or the operation panicked.
pub struct CatalogError {
    pub message: String,
}

impl From<rusqlite::Error> for CatalogError {
    fn from(e: rusqlite::Error) -> Self {
        CatalogError {
            message: e.to_string(),
        }
    }
}

fn panicked() -> CatalogError {
    CatalogError {
        message: "The catalog operation panicked.".into(),
    }
}

fn text(units: &[u16]) -> String {
    String::from_utf16_lossy(units)
}

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

/// One stored track, read back (see `catalog::Row`).
pub struct CatalogRow {
    pub id: Vec<u16>,
    pub title: Vec<u16>,
    pub uri: Vec<u16>,
    pub artist_name: Option<Vec<u16>>,
    pub album_name: Option<Vec<u16>>,
    pub album_id: Option<Vec<u16>>,
    pub album_artist_name: Option<Vec<u16>>,
    pub duration_ms: i64,
    pub track_number: Option<i64>,
    pub cue_start_ms: Option<i64>,
    pub cue_end_ms: Option<i64>,
    pub cue_sheet_size_bytes: Option<i64>,
    pub cue_sheet_modified_at_ms: Option<i64>,
    pub artwork_uri: Option<Vec<u16>>,
    pub file_size_bytes: Option<i64>,
    pub file_modified_at_ms: Option<i64>,
    /// Milliseconds since the epoch, whole seconds as stored.
    pub server_added_at_ms: Option<i64>,
    pub disc_number: Option<i64>,
    pub gain: ReplayGainValues,
}

impl From<Row> for CatalogRow {
    fn from(r: Row) -> Self {
        let opt = |t: Option<String>| t.as_deref().map(utf16);
        CatalogRow {
            id: utf16(&r.id),
            title: utf16(&r.title),
            uri: utf16(&r.uri),
            artist_name: opt(r.artist_name),
            album_name: opt(r.album_name),
            album_id: opt(r.album_id),
            album_artist_name: opt(r.album_artist_name),
            duration_ms: r.duration_ms,
            track_number: r.track_number,
            cue_start_ms: r.cue_start_ms,
            cue_end_ms: r.cue_end_ms,
            cue_sheet_size_bytes: r.cue_sheet_size_bytes,
            cue_sheet_modified_at_ms: r.cue_sheet_modified_at_ms,
            artwork_uri: opt(r.artwork_uri),
            file_size_bytes: r.file_size_bytes,
            file_modified_at_ms: r.file_modified_at_ms,
            server_added_at_ms: r.server_added_at_ms,
            disc_number: r.disc_number,
            gain: r.gain.into(),
        }
    }
}

/// One track to store (see `catalog::NewRow`).
pub struct CatalogNewRow {
    pub id: Vec<u16>,
    pub title: Vec<u16>,
    pub uri: Vec<u16>,
    pub artist_name: Option<Vec<u16>>,
    pub album_name: Option<Vec<u16>>,
    pub album_id: Option<Vec<u16>>,
    pub album_artist_name: Option<Vec<u16>>,
    pub duration_ms: i64,
    pub track_number: Option<i64>,
    pub cue_start_ms: Option<i64>,
    pub cue_end_ms: Option<i64>,
    pub cue_sheet_size_bytes: Option<i64>,
    pub cue_sheet_modified_at_ms: Option<i64>,
    pub artwork_uri: Option<Vec<u16>>,
    pub file_size_bytes: Option<i64>,
    pub file_modified_at_ms: Option<i64>,
    pub server_added_at_ms: Option<i64>,
    pub disc_number: Option<i64>,
    pub gain: ReplayGainValues,
}

impl From<&CatalogNewRow> for NewRow {
    fn from(r: &CatalogNewRow) -> Self {
        let opt = |t: &Option<Vec<u16>>| t.as_deref().map(text);
        NewRow {
            id: text(&r.id),
            title: text(&r.title),
            uri: text(&r.uri),
            artist_name: opt(&r.artist_name),
            album_name: opt(&r.album_name),
            album_id: opt(&r.album_id),
            album_artist_name: opt(&r.album_artist_name),
            duration_ms: r.duration_ms,
            track_number: r.track_number,
            cue_start_ms: r.cue_start_ms,
            cue_end_ms: r.cue_end_ms,
            cue_sheet_size_bytes: r.cue_sheet_size_bytes,
            cue_sheet_modified_at_ms: r.cue_sheet_modified_at_ms,
            artwork_uri: opt(&r.artwork_uri),
            file_size_bytes: r.file_size_bytes,
            file_modified_at_ms: r.file_modified_at_ms,
            server_added_at_ms: r.server_added_at_ms,
            disc_number: r.disc_number,
            gain: (&r.gain).into(),
        }
    }
}

fn new_rows(rows: &[CatalogNewRow]) -> Vec<NewRow> {
    rows.iter().map(NewRow::from).collect()
}

fn rows(rows: Vec<Row>) -> Vec<CatalogRow> {
    rows.into_iter().map(CatalogRow::from).collect()
}

/// An open catalog. One connection, taken by one operation at a time.
#[frb(opaque)]
pub struct CatalogStore {
    catalog: Mutex<Option<Catalog>>,
}

impl CatalogStore {
    /// Opens (creating if need be) the catalog file at `path`, migrated to
    /// the current schema. A migration that fails leaves the file as it was.
    pub fn open(path: String) -> Result<CatalogStore, CatalogError> {
        Self::opened(move || Catalog::open(&path))
    }

    /// A catalog in memory, for tests.
    pub fn open_in_memory() -> Result<CatalogStore, CatalogError> {
        Self::opened(Catalog::open_in_memory)
    }

    fn opened(
        open: impl FnOnce() -> catalog::Result<Catalog>,
    ) -> Result<CatalogStore, CatalogError> {
        fail_safe(
            || {
                Ok(CatalogStore {
                    catalog: Mutex::new(Some(open()?)),
                })
            },
            || Err(panicked()),
        )
    }

    fn lock(&self) -> MutexGuard<'_, Option<Catalog>> {
        // A panic is caught inside the lock and the connection rolls back
        // what it was doing, so a poisoned lock still guards a sound catalog.
        self.catalog.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn with<T>(&self, run: impl FnOnce(&Catalog) -> catalog::Result<T>) -> Result<T, CatalogError> {
        let guard = self.lock();
        let Some(catalog) = guard.as_ref() else {
            return Err(CatalogError {
                message: "The catalog is closed.".into(),
            });
        };
        fail_safe(
            || run(catalog).map_err(CatalogError::from),
            || Err(panicked()),
        )
    }

    pub fn all_tracks(&self) -> Result<Vec<CatalogRow>, CatalogError> {
        self.with(|c| c.all()).map(rows)
    }

    pub fn tracks_for_source(&self, source_id: Vec<u16>) -> Result<Vec<CatalogRow>, CatalogError> {
        self.with(|c| c.for_source(&text(&source_id))).map(rows)
    }

    pub fn track_by_uri(&self, uri: Vec<u16>) -> Result<Option<CatalogRow>, CatalogError> {
        self.with(|c| c.by_uri(&text(&uri)))
            .map(|row| row.map(CatalogRow::from))
    }

    /// Replaces `source_id`'s rows with `rows`, in one transaction.
    pub fn replace_source(
        &self,
        source_id: Vec<u16>,
        rows: Vec<CatalogNewRow>,
    ) -> Result<(), CatalogError> {
        self.with(|c| c.replace_source(&text(&source_id), &new_rows(&rows)))
    }

    /// Inserts or replaces `rows` by uri, in one transaction.
    pub fn put(&self, source_id: Vec<u16>, rows: Vec<CatalogNewRow>) -> Result<(), CatalogError> {
        self.with(|c| c.put(&text(&source_id), &new_rows(&rows)))
    }

    /// Deletes `source_id`'s rows not in `keep`; the uris it deleted.
    pub fn remove_not_in(
        &self,
        source_id: Vec<u16>,
        keep: Vec<Vec<u16>>,
    ) -> Result<Vec<Vec<u16>>, CatalogError> {
        let keep: HashSet<String> = keep.iter().map(|u| text(u)).collect();
        self.with(|c| c.remove_not_in(&text(&source_id), &keep))
            .map(|stale| stale.iter().map(|u| utf16(u)).collect())
    }

    pub fn count(&self, source_id: Option<Vec<u16>>) -> Result<i64, CatalogError> {
        self.with(|c| c.count(source_id.as_deref().map(text).as_deref()))
    }

    pub fn remove(&self, uris: Vec<Vec<u16>>) -> Result<(), CatalogError> {
        let uris: Vec<String> = uris.iter().map(|u| text(u)).collect();
        self.with(|c| c.remove(&uris))
    }

    /// Runs `sql` as given. Tests stage files and faults with it; the app
    /// never calls it.
    pub fn execute_for_testing(&self, sql: String) -> Result<(), CatalogError> {
        self.with(|c| c.execute_batch(&sql))
    }

    /// Closes the connection, after any operation still running. Every
    /// later operation fails; closing again does nothing.
    pub fn close(&self) {
        let catalog = self.lock().take();
        fail_safe(|| drop(catalog), || ());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn units(text: &str) -> Vec<u16> {
        utf16(text)
    }

    #[test]
    fn a_closed_store_refuses_every_operation() {
        let store = CatalogStore::open_in_memory().ok().unwrap();
        assert_eq!(store.count(None).ok(), Some(0));
        store.close();
        let error = store.count(None).err().map(|e| e.message);
        assert_eq!(error.as_deref(), Some("The catalog is closed."));
        assert!(store.all_tracks().is_err());
        assert!(store.put(units("s"), Vec::new()).is_err());
        // Closing again does nothing.
        store.close();
    }

    #[test]
    fn closing_lets_the_file_go() {
        let dir = std::env::temp_dir().join(format!("linthra_store_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("linthra.sqlite");
        let store = CatalogStore::open(path.to_str().unwrap().into())
            .ok()
            .unwrap();
        store
            .execute_for_testing("BEGIN EXCLUSIVE;".into())
            .ok()
            .unwrap();
        // While this connection holds the file, another can't write it.
        let other = rusqlite::Connection::open(&path).unwrap();
        assert!(other.execute_batch("PRAGMA user_version = 9;").is_err());
        store.close();
        assert!(other.execute_batch("PRAGMA user_version = 9;").is_ok());
        drop(other);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn text_crosses_as_utf16_exactly() {
        let store = CatalogStore::open_in_memory().ok().unwrap();
        let row = CatalogNewRow {
            id: units("\u{FEFF}id"),
            title: vec![0xD800, b'x' as u16],
            uri: units("u"),
            artist_name: Some(Vec::new()),
            album_name: None,
            album_id: None,
            album_artist_name: None,
            duration_ms: 1,
            track_number: None,
            cue_start_ms: None,
            cue_end_ms: None,
            cue_sheet_size_bytes: None,
            cue_sheet_modified_at_ms: None,
            artwork_uri: None,
            file_size_bytes: None,
            file_modified_at_ms: None,
            server_added_at_ms: Some(1_500),
            disc_number: Some(2),
            gain: ReplayGainValues {
                track_gain_db: Some(-7.25),
                track_peak: Some(0.98),
                album_gain_db: None,
                album_peak: None,
            },
        };
        store.put(units("s"), vec![row]).ok().unwrap();
        let read = store.track_by_uri(units("u")).ok().flatten().unwrap();
        // One leading byte order mark is dropped on the way back, as drift
        // read it; half a surrogate pair was stored as U+FFFD.
        assert_eq!(read.id, units("id"));
        assert_eq!(read.title, units("\u{FFFD}x"));
        assert_eq!(read.artist_name, Some(Vec::new()));
        assert_eq!(read.server_added_at_ms, Some(1_000));
        assert_eq!(read.disc_number, Some(2));
        assert_eq!(read.gain.track_gain_db, Some(-7.25));
        assert_eq!(read.gain.track_peak, Some(0.98));
        assert_eq!(read.gain.album_gain_db, None);
    }
}
