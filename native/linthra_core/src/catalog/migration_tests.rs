//! Each earlier schema, built by hand as the release that wrote it left it,
//! then opened: every row survives with every value, the new columns read
//! back empty and take writes, the `source_id` index is there and used, and
//! the file ends at [SCHEMA_VERSION].

use rusqlite::Connection;

use super::*;
use crate::replay_gain::Gain;

const V1: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT, album_name TEXT, \
duration_ms INTEGER NOT NULL DEFAULT 0, track_number INTEGER, artwork_uri TEXT, \
PRIMARY KEY (id));";

const V2: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT NULL, album_name TEXT NULL, \
duration_ms INTEGER NOT NULL DEFAULT 0, track_number INTEGER NULL, artwork_uri TEXT NULL, \
PRIMARY KEY (uri));";

/// v3 added the album grouping columns; v4 only the index.
const V3: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT NULL, album_name TEXT NULL, \
album_id TEXT NULL, album_artist_name TEXT NULL, duration_ms INTEGER NOT NULL DEFAULT 0, \
track_number INTEGER NULL, artwork_uri TEXT NULL, PRIMARY KEY (uri));";

const V5: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT, album_name TEXT, album_id TEXT, \
album_artist_name TEXT, duration_ms INTEGER NOT NULL DEFAULT 0, track_number INTEGER, \
artwork_uri TEXT, file_size_bytes INTEGER, file_modified_at_ms INTEGER, PRIMARY KEY (uri));";

const V6: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT NULL, album_name TEXT NULL, \
album_id TEXT NULL, album_artist_name TEXT NULL, duration_ms INTEGER NOT NULL DEFAULT 0, \
track_number INTEGER NULL, artwork_uri TEXT NULL, file_size_bytes INTEGER NULL, \
file_modified_at_ms INTEGER NULL, server_added_at INTEGER NULL, PRIMARY KEY (uri));";

/// v7, the last schema without discs: v6 plus the CUE columns at the end,
/// as the add-column steps leave them.
const V7: &str = "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, \
title TEXT NOT NULL, uri TEXT NOT NULL, artist_name TEXT NULL, album_name TEXT NULL, \
album_id TEXT NULL, album_artist_name TEXT NULL, duration_ms INTEGER NOT NULL DEFAULT 0, \
track_number INTEGER NULL, artwork_uri TEXT NULL, file_size_bytes INTEGER NULL, \
file_modified_at_ms INTEGER NULL, server_added_at INTEGER NULL, cue_start_ms INTEGER NULL, \
cue_end_ms INTEGER NULL, cue_sheet_size_bytes INTEGER NULL, \
cue_sheet_modified_at_ms INTEGER NULL, PRIMARY KEY (uri));";

const INDEX: &str = "CREATE INDEX tracks_source_id ON tracks (source_id);";

/// A file of `version` built from `statements`, then opened.
fn from(version: i64, statements: &[&str]) -> Catalog {
    let conn = Connection::open_in_memory().unwrap();
    for statement in statements {
        conn.execute_batch(statement).unwrap();
    }
    conn.execute_batch(&format!("PRAGMA user_version = {version};"))
        .unwrap();
    Catalog::migrated(conn).unwrap()
}

fn version(catalog: &Catalog) -> i64 {
    catalog
        .conn
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .unwrap()
}

/// SQLite's own catalog reports an index on `tracks.source_id`.
fn has_source_index(catalog: &Catalog) -> bool {
    catalog
        .conn
        .query_row(
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' \
             AND tbl_name = 'tracks' AND sql LIKE '%source_id%'",
            [],
            |r| r.get::<_, i64>(0),
        )
        .unwrap()
        > 0
}

fn tables(catalog: &Catalog) -> Vec<String> {
    let mut statement = catalog
        .conn
        .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
        .unwrap();
    let names = statement
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<rusqlite::Result<Vec<String>>>()
        .unwrap();
    names
}

fn row<'a>(rows: &'a [Row], uri: &str) -> &'a Row {
    rows.iter().find(|r| r.uri == uri).unwrap()
}

fn new_row(uri: &str) -> NewRow {
    NewRow {
        id: uri.into(),
        title: uri.into(),
        uri: uri.into(),
        ..NewRow::default()
    }
}

/// Writes a row using every column a later version added.
fn takes_new_columns(catalog: &Catalog) {
    catalog
        .put(
            "local",
            &[NewRow {
                album_id: Some("album-1".into()),
                album_artist_name: Some("Main Artist".into()),
                cue_start_ms: Some(0),
                cue_end_ms: Some(60_000),
                cue_sheet_size_bytes: Some(512),
                cue_sheet_modified_at_ms: Some(1_700_000_000_000),
                file_size_bytes: Some(4096),
                file_modified_at_ms: Some(1_700_000_000_000),
                server_added_at_ms: Some(1_793_449_800_000),
                disc_number: Some(2),
                gain: GAIN,
                ..new_row("/music/new.flac")
            }],
        )
        .unwrap();
    let written = catalog.by_uri("/music/new.flac").unwrap().unwrap();
    assert_eq!(written.album_id.as_deref(), Some("album-1"));
    assert_eq!(written.album_artist_name.as_deref(), Some("Main Artist"));
    assert_eq!(written.cue_end_ms, Some(60_000));
    assert_eq!(written.cue_sheet_size_bytes, Some(512));
    assert_eq!(written.cue_sheet_modified_at_ms, Some(1_700_000_000_000));
    assert_eq!(written.file_size_bytes, Some(4096));
    assert_eq!(written.file_modified_at_ms, Some(1_700_000_000_000));
    assert_eq!(written.server_added_at_ms, Some(1_793_449_800_000));
    assert_eq!(written.disc_number, Some(2));
    assert_eq!(written.gain, GAIN);
}

const GAIN: Gain = Gain {
    track_gain_db: Some(-7.03),
    track_peak: Some(0.988553),
    album_gain_db: Some(-6.0),
    album_peak: None,
};

/// What the release before gains left: every row stays, without one until its
/// source is read again.
#[test]
fn v8_gets_gains_and_keeps_every_value() {
    let catalog = from(
        8,
        &[
            V7,
            INDEX,
            "ALTER TABLE tracks ADD COLUMN disc_number INTEGER NULL;",
            "INSERT INTO tracks (id, source_id, title, uri, disc_number, duration_ms, \
             file_size_bytes, file_modified_at_ms) \
             VALUES ('a', 'local', 'A', '/music/a.flac', 3, 200000, 4096, 1700000000000);",
        ],
    );
    let old = catalog.by_uri("/music/a.flac").unwrap().unwrap();
    assert_eq!((old.title.as_str(), old.disc_number), ("A", Some(3)));
    assert_eq!(
        (old.duration_ms, old.file_size_bytes),
        (200_000, Some(4096))
    );
    assert_eq!(old.gain, Gain::default());
    takes_new_columns(&catalog);
    // The next reading of the file changes nothing but its gain: it is
    // written all the same.
    let again = NewRow {
        gain: GAIN,
        ..new_row("/music/new.flac")
    };
    catalog.put("local", &[new_row("/music/new.flac")]).unwrap();
    catalog.put("local", &[again]).unwrap();
    let read = catalog.by_uri("/music/new.flac").unwrap().unwrap();
    assert_eq!(read.gain, GAIN);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

/// An upgrade that stopped with some of the columns in place.
#[test]
fn v8_with_some_gain_columns_already_there() {
    for claims in [8, SCHEMA_VERSION] {
        let catalog = from(
            claims,
            &[
                V7,
                INDEX,
                "ALTER TABLE tracks ADD COLUMN disc_number INTEGER NULL;",
                "ALTER TABLE tracks ADD COLUMN track_gain_db REAL NULL;",
            ],
        );
        takes_new_columns(&catalog);
        assert_eq!(version(&catalog), SCHEMA_VERSION);
    }
}

/// A gain no song has, in a file something else wrote: played by it, the
/// song would be silent.
#[test]
fn a_broken_gain_reads_as_none() {
    let catalog = Catalog::open_in_memory().unwrap();
    catalog.put("local", &[new_row("/music/a.flac")]).unwrap();
    for value in ["-700.0", "'loud'", "x'00'", "9e999"] {
        catalog
            .execute_batch(&format!("UPDATE tracks SET track_gain_db = {value};"))
            .unwrap();
        let read = catalog.by_uri("/music/a.flac").unwrap().unwrap();
        assert_eq!(read.gain, Gain::default(), "{value}");
    }
}

#[test]
fn v2_keeps_every_row_and_value() {
    let catalog = from(
        2,
        &[
            V2,
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, album_name, \
             duration_ms, track_number, artwork_uri) VALUES ('t1', 'jellyfin', 'One', \
             'jellyfin:t1', 'Adele', '25', 180000, 1, 'https://media.example/a.jpg');",
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, album_name, \
             duration_ms, track_number, artwork_uri) VALUES ('t2', 'subsonic', 'Two', \
             'subsonic:t2', 'Queen', 'Greatest Hits', 240000, 2, NULL);",
            "INSERT INTO tracks (id, source_id, title, uri, duration_ms) VALUES \
             ('/music/a.mp3', 'local', 'A', '/music/a.mp3', 0);",
        ],
    );
    let rows = catalog.all().unwrap();
    assert_eq!(rows.len(), 3);
    assert_eq!(
        row(&rows, "jellyfin:t1"),
        &Row {
            id: "t1".into(),
            title: "One".into(),
            uri: "jellyfin:t1".into(),
            artist_name: Some("Adele".into()),
            album_name: Some("25".into()),
            duration_ms: 180_000,
            track_number: Some(1),
            artwork_uri: Some("https://media.example/a.jpg".into()),
            ..Row::default()
        }
    );
    assert_eq!(catalog.for_source("jellyfin").unwrap().len(), 1);
    let subsonic = row(&rows, "subsonic:t2");
    assert_eq!(subsonic.album_name.as_deref(), Some("Greatest Hits"));
    assert_eq!(subsonic.artwork_uri, None);
    let local = row(&rows, "/music/a.mp3");
    assert_eq!(local.title, "A");
    assert_eq!(local.artist_name, None);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
    assert!(has_source_index(&catalog));
    takes_new_columns(&catalog);
}

#[test]
fn v3_keeps_its_album_ids_and_gets_the_index() {
    let catalog = from(
        3,
        &[
            V3,
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, album_name, \
             album_id, album_artist_name, duration_ms, track_number, artwork_uri) VALUES \
             ('t1', 'jellyfin', 'One', 'jellyfin:t1', 'Adele', '25', 'jellyfin:al-1', \
             'Adele', 180000, 1, 'https://media.example/a.jpg');",
            "INSERT INTO tracks (id, source_id, title, uri, duration_ms) \
             VALUES ('t2', 'subsonic', 'Two', 'subsonic:t2', 240000);",
        ],
    );
    let rows = catalog.all().unwrap();
    assert_eq!(rows.len(), 2);
    let jellyfin = row(&rows, "jellyfin:t1");
    assert_eq!(jellyfin.album_id.as_deref(), Some("jellyfin:al-1"));
    assert_eq!(jellyfin.album_artist_name.as_deref(), Some("Adele"));
    assert_eq!(row(&rows, "subsonic:t2").album_id, None);
    assert!(has_source_index(&catalog));
    assert_eq!(version(&catalog), SCHEMA_VERSION);

    // The delete a re-sync runs only takes its own source, off the index.
    catalog.replace_source("jellyfin", &[]).unwrap();
    assert_eq!(uris(&catalog), ["subsonic:t2"]);
    let plan: String = catalog
        .conn
        .prepare("EXPLAIN QUERY PLAN DELETE FROM tracks WHERE source_id = 'x'")
        .unwrap()
        .query_map([], |r| r.get::<_, String>(3))
        .unwrap()
        .collect::<rusqlite::Result<Vec<_>>>()
        .unwrap()
        .join(" ");
    assert!(!plan.contains("SCAN tracks"), "{plan}");
    assert!(plan.contains("tracks_source_id"), "{plan}");
}

fn uris(catalog: &Catalog) -> Vec<String> {
    catalog.all().unwrap().into_iter().map(|r| r.uri).collect()
}

#[test]
fn v4_rows_survive_with_no_stamps() {
    let catalog = from(
        4,
        &[
            V3,
            INDEX,
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, album_name, \
             duration_ms, track_number) VALUES ('t1', 'local', 'One', '/music/one.mp3', \
             'A', 'B', 1000, 1);",
            "INSERT INTO tracks (id, source_id, title, uri, duration_ms) VALUES \
             ('t2', 'jellyfin', 'Two', 'jellyfin:t2', 2000);",
        ],
    );
    let rows = catalog.all().unwrap();
    assert_eq!(rows.len(), 2);
    let local = row(&rows, "/music/one.mp3");
    assert_eq!(local.artist_name.as_deref(), Some("A"));
    assert_eq!(local.duration_ms, 1000);
    assert_eq!(
        (local.file_size_bytes, local.file_modified_at_ms),
        (None, None)
    );
    assert!(has_source_index(&catalog));
    takes_new_columns(&catalog);
}

#[test]
fn v5_keeps_its_stamps_and_takes_server_dates() {
    let catalog = from(
        5,
        &[
            V5,
            INDEX,
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, file_size_bytes) \
             VALUES ('t1', 'local', 'Old Song', '/music/old.flac', 'Old Artist', 2048);",
        ],
    );
    let old = catalog.by_uri("/music/old.flac").unwrap().unwrap();
    assert_eq!(old.title, "Old Song");
    assert_eq!(old.artist_name.as_deref(), Some("Old Artist"));
    assert_eq!(old.file_size_bytes, Some(2048));
    assert_eq!(old.server_added_at_ms, None);
    takes_new_columns(&catalog);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

#[test]
fn v6_gets_cue_positions_and_keeps_its_tracks() {
    let catalog = from(
        6,
        &[
            V6,
            INDEX,
            "INSERT INTO tracks (id, source_id, title, uri, duration_ms) \
             VALUES ('old', 'local', 'Existing', '/music/old.flac', 120000);",
        ],
    );
    let old = catalog.by_uri("/music/old.flac").unwrap().unwrap();
    assert_eq!(old.title, "Existing");
    assert_eq!(old.duration_ms, 120_000);
    assert_eq!((old.cue_start_ms, old.cue_end_ms), (None, None));
    takes_new_columns(&catalog);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

#[test]
fn v7_gets_disc_numbers_and_keeps_every_value() {
    let catalog = from(
        7,
        &[
            V7,
            INDEX,
            "INSERT INTO tracks (id, source_id, title, uri, album_id, duration_ms, \
             track_number, file_size_bytes, file_modified_at_ms, cue_start_ms, cue_end_ms) \
             VALUES ('d2', 'local', 'Disc two, one', 'content://doc/d2', 'album-1', 200000, \
             1, 4096, 1700000000000, 5000, 9000);",
        ],
    );
    let old = catalog.by_uri("content://doc/d2").unwrap().unwrap();
    assert_eq!(old.title, "Disc two, one");
    assert_eq!(old.album_id.as_deref(), Some("album-1"));
    assert_eq!(old.track_number, Some(1));
    assert_eq!(old.file_size_bytes, Some(4096));
    assert_eq!((old.cue_start_ms, old.cue_end_ms), (Some(5000), Some(9000)));
    // Read as no disc until the source is scanned again.
    assert_eq!(old.disc_number, None);
    takes_new_columns(&catalog);
    // The next scan's rows replace it with the disc they read.
    catalog
        .replace_source(
            "local",
            &[NewRow {
                disc_number: Some(2),
                track_number: Some(1),
                ..new_row("content://doc/d2")
            }],
        )
        .unwrap();
    let rescanned = catalog.by_uri("content://doc/d2").unwrap().unwrap();
    assert_eq!(rescanned.disc_number, Some(2));
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

/// A v7 file whose disc column an interrupted upgrade already added (the
/// version was never written): the column isn't added twice.
#[test]
fn v7_with_the_disc_column_already_there() {
    let catalog = from(
        7,
        &[
            V7,
            INDEX,
            "ALTER TABLE tracks ADD COLUMN disc_number INTEGER NULL;",
            "INSERT INTO tracks (id, source_id, title, uri, disc_number) \
             VALUES ('a', 'local', 'A', '/music/a.flac', 3);",
        ],
    );
    let a = catalog.by_uri("/music/a.flac").unwrap().unwrap();
    assert_eq!(a.disc_number, Some(3));
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

#[test]
fn a_fresh_file_has_the_whole_schema() {
    let catalog = Catalog::open_in_memory().unwrap();
    assert!(has_source_index(&catalog));
    assert_eq!(version(&catalog), SCHEMA_VERSION);
    takes_new_columns(&catalog);
}

/// Schema v1 keyed `tracks` on the bare id, so two rows could share a uri.
/// The rebuild keeps one of them whole, instead of hitting the new primary
/// key and leaving a catalog that fails to open on every launch.
#[test]
fn v1_with_two_rows_for_one_uri_upgrades_to_one() {
    let catalog = from(
        1,
        &[
            V1,
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, duration_ms) \
             VALUES ('101', 'jellyfin', 'First copy', 'jellyfin:101', 'Adele', 1000);",
            "INSERT INTO tracks (id, source_id, title, uri, artist_name, duration_ms) \
             VALUES ('legacy-101', 'jellyfin', 'Second copy', 'jellyfin:101', 'Adele', 2000);",
            "INSERT INTO tracks (id, source_id, title, uri, duration_ms) \
             VALUES ('7', 'local', 'Local song', 'file:///7.flac', 0);",
        ],
    );
    let rows = catalog.all().unwrap();
    assert_eq!(rows.len(), 2);
    let shared = row(&rows, "jellyfin:101");
    assert!(
        [("101", "First copy"), ("legacy-101", "Second copy")]
            .contains(&(shared.id.as_str(), shared.title.as_str())),
        "{shared:?}"
    );
    assert_eq!(shared.artist_name.as_deref(), Some("Adele"));
    let local = row(&rows, "file:///7.flac");
    assert_eq!(local.title, "Local song");
    assert_eq!(local.file_size_bytes, None);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
    assert!(has_source_index(&catalog));
    assert_eq!(tables(&catalog), ["tracks"]);

    catalog
        .replace_source(
            "jellyfin",
            &[new_row("jellyfin:101"), new_row("jellyfin:202")],
        )
        .unwrap();
    assert_eq!(catalog.for_source("jellyfin").unwrap().len(), 2);
    assert_eq!(catalog.for_source("local").unwrap().len(), 1);
}

/// A temporary directory for one test's catalog file.
struct Dir(std::path::PathBuf);

impl Dir {
    fn new(name: &str) -> Dir {
        let dir = std::env::temp_dir().join(format!("linthra_{name}_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        Dir(dir)
    }

    fn file(&self) -> String {
        self.0.join("linthra.sqlite").to_str().unwrap().into()
    }
}

impl Drop for Dir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// This release creates the file and stores one local track, stamps and
/// album id included.
fn create_with_one_track(path: &str) {
    Catalog::open(path)
        .unwrap()
        .put(
            "local",
            &[NewRow {
                album_id: Some("album-1".into()),
                file_size_bytes: Some(4096),
                file_modified_at_ms: Some(1_700_000_000_000),
                disc_number: Some(2),
                ..new_row("/music/one.mp3")
            }],
        )
        .unwrap();
}

/// An older release opening the file: it reads the rows it knows, has no
/// migration step for a version it never heard of, and records its own
/// version on the way in.
fn open_with_older_release(path: &str, older: i64) {
    let conn = Connection::open(path).unwrap();
    let title: String = conn
        .query_row("SELECT title FROM tracks", [], |r| r.get(0))
        .unwrap();
    assert_eq!(title, "/music/one.mp3");
    conn.execute_batch(&format!("PRAGMA user_version = {older};"))
        .unwrap();
}

#[test]
fn coming_back_from_an_older_release_keeps_the_library() {
    for older in [3, 4, 5, 6, 7, 8] {
        let dir = Dir::new(&format!("older_{older}"));
        create_with_one_track(&dir.file());
        open_with_older_release(&dir.file(), older);

        let catalog = Catalog::open(&dir.file()).unwrap();
        let one = catalog.by_uri("/music/one.mp3").unwrap().unwrap();
        assert_eq!(one.album_id.as_deref(), Some("album-1"));
        assert_eq!(one.file_size_bytes, Some(4096));
        assert_eq!(one.file_modified_at_ms, Some(1_700_000_000_000));
        // A release without discs left the column alone, so it comes back.
        assert_eq!(one.disc_number, Some(2));
        assert!(has_source_index(&catalog));
        assert_eq!(version(&catalog), SCHEMA_VERSION);
        catalog.put("local", &[new_row("/music/two.mp3")]).unwrap();
        assert_eq!(catalog.count(None).unwrap(), 2);
    }
}

#[test]
fn a_newer_file_opens_and_records_this_version() {
    let dir = Dir::new("newer");
    create_with_one_track(&dir.file());
    Connection::open(dir.file())
        .unwrap()
        .execute_batch("PRAGMA user_version = 10;")
        .unwrap();
    let catalog = Catalog::open(&dir.file()).unwrap();
    assert_eq!(catalog.count(None).unwrap(), 1);
    assert_eq!(version(&catalog), SCHEMA_VERSION);
}

/// drift recorded the version only after creating the schema, outside any
/// transaction, so a first launch cut off in between left schema with no
/// version behind it, and the next launch creates again over it.
#[test]
fn a_first_launch_cut_off_before_its_version_was_recorded() {
    for index_created in [true, false] {
        let dir = Dir::new(&format!("cut_{index_created}"));
        drop(Catalog::open(&dir.file()).unwrap());
        let conn = Connection::open(dir.file()).unwrap();
        if !index_created {
            conn.execute_batch("DROP INDEX tracks_source_id;").unwrap();
        }
        conn.execute_batch("PRAGMA user_version = 0;").unwrap();
        drop(conn);

        let catalog = Catalog::open(&dir.file()).unwrap();
        assert!(catalog.all().unwrap().is_empty());
        catalog.put("local", &[new_row("/music/one.mp3")]).unwrap();
        assert_eq!(catalog.count(None).unwrap(), 1);
        assert!(has_source_index(&catalog));
        assert_eq!(version(&catalog), SCHEMA_VERSION);
    }
}
