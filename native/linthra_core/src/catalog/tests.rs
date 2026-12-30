//! Replays test/fixtures/catalog_migration_cases.txt, recorded from drift:
//! each case stages a catalog file of some earlier shape and version, opens
//! it, and compares the whole file afterwards (version, schema entries and
//! every row, raw) with what drift left, plus the columns added since.

use std::collections::HashSet;

use rusqlite::types::ValueRef;
use rusqlite::Connection;

use super::read::{date_ms, int, text};
use super::*;
use crate::dart_num::double_to_string;
use crate::subsonic::json::{self, Value as Json};

const MIGRATIONS: &str = include_str!("../../../../test/fixtures/catalog_migration_cases.txt");

fn dump(conn: &Connection) -> Json {
    let version: i64 = conn
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .unwrap();
    let mut master = conn
        .prepare("SELECT type, name, sql FROM sqlite_master ORDER BY type, name")
        .unwrap();
    let master: Vec<Json> = master
        .query_map([], |r| {
            Ok(Json::Array(vec![
                Json::String(r.get(0)?),
                Json::String(r.get(1)?),
                r.get::<_, Option<String>>(2)?
                    .map_or(Json::Null, Json::String),
            ]))
        })
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    let mut rows = Vec::new();
    let has_table = conn
        .query_row(
            "SELECT 1 FROM sqlite_master WHERE name = 'tracks'",
            [],
            |_| Ok(()),
        )
        .is_ok();
    if has_table {
        let mut statement = conn.prepare("SELECT * FROM tracks ORDER BY rowid").unwrap();
        let names: Vec<String> = statement.column_names().map(str::to_string).collect();
        let mut query = statement.query([]).unwrap();
        while let Some(row) = query.next().unwrap() {
            let mut cells = Vec::new();
            for (i, name) in names.iter().enumerate() {
                let value = match row.get_ref(i).unwrap() {
                    ValueRef::Null => Json::Null,
                    ValueRef::Integer(v) => Json::Int(v),
                    ValueRef::Real(f) => Json::String(format!("r{}", double_to_string(f))),
                    ValueRef::Text(t) => Json::String(String::from_utf8_lossy(t).into_owned()),
                    ValueRef::Blob(_) => panic!("no blobs in the fixture"),
                };
                cells.push(Json::Array(vec![Json::String(name.clone()), value]));
            }
            rows.push(Json::Array(cells));
        }
    }
    Json::Object(vec![
        ("version".into(), Json::Int(version)),
        ("master".into(), Json::Array(master)),
        ("rows".into(), Json::Array(rows)),
    ])
}

fn staged(setup: &Json) -> Connection {
    let conn = Connection::open_in_memory().unwrap();
    let Json::Array(statements) = setup else {
        panic!("setup is a list")
    };
    for statement in statements {
        conn.execute_batch(statement.as_str().unwrap()).unwrap();
    }
    conn
}

/// Written out again rather than taken from the code: this order and these
/// types are what users' files hold.
const ADDED_SINCE_DRIFT: [(&str, &str); 5] = [
    ("disc_number", "INTEGER"),
    ("track_gain_db", "REAL"),
    ("track_peak", "REAL"),
    ("album_gain_db", "REAL"),
    ("album_peak", "REAL"),
];

/// What drift's dump of a case becomes with the columns added since its last
/// schema: the table as SQLite rewrites it for the same `ADD COLUMN`, every
/// row with the new columns empty, and this version.
fn with_columns_since_drift(drift: &Json) -> Json {
    let Json::Object(entries) = drift else {
        panic!("dump is an object")
    };
    let rewrite = |sql: &str| -> String {
        let scratch = Connection::open_in_memory().unwrap();
        scratch.execute_batch(sql).unwrap();
        for (name, kind) in ADDED_SINCE_DRIFT {
            scratch
                .execute_batch(&format!(
                    "ALTER TABLE \"tracks\" ADD COLUMN \"{name}\" {kind} NULL;"
                ))
                .unwrap();
        }
        scratch
            .query_row(
                "SELECT sql FROM sqlite_master WHERE name = 'tracks'",
                [],
                |r| r.get(0),
            )
            .unwrap()
    };
    let entries = entries
        .iter()
        .map(|(key, value)| {
            let value = match (key.as_str(), value) {
                ("version", _) => Json::Int(SCHEMA_VERSION),
                ("master", Json::Array(master)) => Json::Array(
                    master
                        .iter()
                        .map(|entry| match entry {
                            Json::Array(parts) if parts[1].as_str() == Some("tracks") => {
                                let sql = parts[2].as_str().unwrap();
                                Json::Array(vec![
                                    parts[0].clone(),
                                    parts[1].clone(),
                                    Json::String(rewrite(sql)),
                                ])
                            }
                            other => other.clone(),
                        })
                        .collect(),
                ),
                ("rows", Json::Array(rows)) => Json::Array(
                    rows.iter()
                        .map(|row| {
                            let Json::Array(cells) = row else {
                                panic!("row")
                            };
                            let mut cells = cells.clone();
                            cells.extend(ADDED_SINCE_DRIFT.map(|(name, _)| {
                                Json::Array(vec![Json::String(name.into()), Json::Null])
                            }));
                            Json::Array(cells)
                        })
                        .collect(),
                ),
                _ => value.clone(),
            };
            (key.clone(), value)
        })
        .collect();
    Json::Object(entries)
}

/// drift's migrations, each followed by the steps since its last schema.
#[test]
fn migrations_match_drift() {
    let mut cases = 0;
    for line in MIGRATIONS.lines() {
        let case = json::parse(line).unwrap();
        assert_eq!(
            case.get("error"),
            Some(&Json::Null),
            "drift opened every case"
        );
        let want = with_columns_since_drift(case.get("dump").unwrap());
        let catalog = Catalog::migrated(staged(case.get("setup").unwrap())).unwrap();
        assert_eq!(dump(catalog.connection()), want, "case {cases}: {line}");
        // Opening it again changes nothing.
        let again = Catalog::migrated(catalog.conn).unwrap();
        assert_eq!(dump(again.connection()), want);
        cases += 1;
    }
    assert_eq!(cases, 330);
}

fn row(uri: &str) -> NewRow {
    NewRow {
        id: uri.into(),
        title: format!("Title {uri}"),
        uri: uri.into(),
        ..NewRow::default()
    }
}

fn uris(rows: &[Row]) -> Vec<&str> {
    rows.iter().map(|r| r.uri.as_str()).collect()
}

#[test]
fn a_file_opens_again_with_its_rows() {
    let dir = std::env::temp_dir().join(format!("linthra_catalog_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("linthra.sqlite");
    let path = path.to_str().unwrap();
    {
        let catalog = Catalog::open(path).unwrap();
        catalog
            .replace_source("local", &[row("/a"), row("/b")])
            .unwrap();
    }
    let catalog = Catalog::open(path).unwrap();
    assert_eq!(uris(&catalog.all().unwrap()), ["/a", "/b"]);
    drop(catalog);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn a_migration_that_fails_leaves_the_file_as_it_was() {
    // A v2 file whose table already has a column the upgrade adds, under a
    // name SQLite treats as the same one: the ADD COLUMN fails part way.
    let conn = Connection::open_in_memory().unwrap();
    conn.execute_batch(
        "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, title TEXT NOT NULL, \
         uri TEXT NOT NULL, ALBUM_ARTIST_NAME TEXT, PRIMARY KEY (uri)); PRAGMA user_version = 2;",
    )
    .unwrap();
    let before = dump(&conn);
    let catalog = Catalog { conn };
    assert!(catalog.migrate().is_err());
    assert_eq!(dump(&catalog.conn), before);
}

/// A sync goes over the whole library again: what didn't change costs no
/// write.
#[test]
fn a_row_that_says_the_same_isnt_written_again() {
    let catalog = Catalog::open_in_memory().unwrap();
    let written = |rows: &[NewRow]| {
        let before = catalog.conn.total_changes();
        catalog.put("a", rows).unwrap();
        catalog.conn.total_changes() - before
    };
    let other = NewRow {
        disc_number: Some(2),
        ..row("y")
    };
    assert_eq!(written(&[row("x"), row("y")]), 2);
    assert_eq!(written(&[row("x"), row("y")]), 0);
    assert_eq!(written(&[row("x"), other]), 1);
    let y = catalog.by_uri("y").unwrap().unwrap();
    assert_eq!(y.disc_number, Some(2));
    // Back to having none.
    assert_eq!(written(&[row("y")]), 1);
}

#[test]
fn writes_replace_by_uri_and_reads_keep_the_table_order() {
    let catalog = Catalog::open_in_memory().unwrap();
    catalog.put("a", &[row("x"), row("y"), row("x")]).unwrap();
    catalog.put("b", &[row("z")]).unwrap();
    // A row written again stays where it is.
    assert_eq!(uris(&catalog.all().unwrap()), ["x", "y", "z"]);
    catalog.put("b", &[row("y")]).unwrap();
    assert_eq!(uris(&catalog.for_source("a").unwrap()), ["x"]);
    assert_eq!(uris(&catalog.for_source("b").unwrap()), ["y", "z"]);
    assert_eq!(catalog.count(None).unwrap(), 3);
    assert_eq!(catalog.count(Some("b")).unwrap(), 2);
    catalog.replace_source("b", &[row("w")]).unwrap();
    assert_eq!(uris(&catalog.all().unwrap()), ["x", "w"]);
    assert_eq!(
        catalog.by_uri("w").unwrap().map(|r| r.title),
        Some("Title w".into())
    );
    assert_eq!(catalog.by_uri("z").unwrap(), None);
}

#[test]
fn a_failed_write_rolls_back() {
    let catalog = Catalog::open_in_memory().unwrap();
    catalog.replace_source("a", &[row("x")]).unwrap();
    catalog
        .execute_batch(
            "CREATE TRIGGER fail BEFORE INSERT ON tracks WHEN NEW.uri = 'boom' \
             BEGIN SELECT RAISE(ABORT, 'disk I/O error'); END;",
        )
        .unwrap();
    let error = catalog
        .replace_source("a", &[row("y"), row("boom")])
        .unwrap_err();
    assert!(error.to_string().contains("disk I/O error"), "{error}");
    assert!(catalog.put("a", &[row("z"), row("boom")]).is_err());
    assert_eq!(uris(&catalog.all().unwrap()), ["x"]);
}

#[test]
fn removals_chunk_and_return_what_went() {
    let catalog = Catalog::open_in_memory().unwrap();
    let many: Vec<NewRow> = (0..1203).map(|i| row(&format!("u{i}"))).collect();
    catalog.put("s", &many).unwrap();
    catalog.put("t", &[row("t1")]).unwrap();
    let keep: HashSet<String> = (0..1203).step_by(2).map(|i| format!("u{i}")).collect();
    let stale = catalog.remove_not_in("s", &keep).unwrap();
    assert_eq!(stale.len(), 601);
    assert_eq!(stale.first().map(String::as_str), Some("u1"));
    assert_eq!(stale.last().map(String::as_str), Some("u1201"));
    assert_eq!(catalog.count(Some("s")).unwrap(), 602);
    assert_eq!(catalog.count(Some("t")).unwrap(), 1);

    let all: Vec<String> = (0..40_000)
        .map(|i| format!("u{i}"))
        .chain(["t1".into()])
        .collect();
    catalog.remove(&all).unwrap();
    assert_eq!(catalog.count(None).unwrap(), 0);
}

#[test]
fn dates_are_stored_as_seconds() {
    let catalog = Catalog::open_in_memory().unwrap();
    for (ms, stored) in [
        (1_999, 1),
        (-1_999, -1),
        (999, 0),
        (1_700_000_000_123, 1_700_000_000),
    ] {
        catalog
            .replace_source(
                "s",
                &[NewRow {
                    server_added_at_ms: Some(ms),
                    ..row("u")
                }],
            )
            .unwrap();
        let raw: i64 = catalog
            .conn
            .query_row("SELECT server_added_at FROM tracks", [], |r| r.get(0))
            .unwrap();
        assert_eq!(raw, stored);
        assert_eq!(
            catalog.all().unwrap()[0].server_added_at_ms,
            Some(stored * 1000)
        );
    }
}

#[test]
fn values_read_as_drift_read_them() {
    assert_eq!(
        text(ValueRef::Text("\u{FEFF}\u{FEFF}x".as_bytes())),
        Some("\u{FEFF}x".into())
    );
    assert_eq!(text(ValueRef::Text(b"a\0b")), Some("a\0b".into()));
    assert_eq!(text(ValueRef::Text(b"\xFFok")), Some("\u{FFFD}ok".into()));
    assert_eq!(
        text(ValueRef::Blob(&[1, 2, 255])),
        Some("[1, 2, 255]".into())
    );
    assert_eq!(text(ValueRef::Blob(&[])), Some("[]".into()));
    assert_eq!(text(ValueRef::Integer(-5)), Some("-5".into()));
    assert_eq!(text(ValueRef::Real(3.5)), Some("3.5".into()));
    assert_eq!(text(ValueRef::Null), None);

    assert_eq!(int(ValueRef::Integer(7)), Some(7));
    assert_eq!(int(ValueRef::Real(-3.9)), Some(-3));
    assert_eq!(int(ValueRef::Real(1e300)), Some(i64::MAX));
    assert_eq!(int(ValueRef::Real(f64::INFINITY)), None);
    assert_eq!(int(ValueRef::Text(b" 7 ")), Some(7));
    assert_eq!(int(ValueRef::Text(b"-0x10")), Some(-16));
    assert_eq!(int(ValueRef::Text(b"0xFFFFFFFFFFFFFFFF")), Some(-1));
    assert_eq!(int(ValueRef::Text(b"+5")), Some(5));
    assert_eq!(int(ValueRef::Text(b"12abc")), None);
    assert_eq!(int(ValueRef::Text(b"")), None);
    assert_eq!(int(ValueRef::Blob(&[1])), None);
    assert_eq!(int(ValueRef::Null), None);

    assert_eq!(date_ms(8_640_000_000_000), Some(8_640_000_000_000_000));
    assert_eq!(date_ms(-8_640_000_000_000), Some(-8_640_000_000_000_000));
    assert_eq!(date_ms(8_640_000_000_001), None);
    assert_eq!(date_ms(-8_640_000_000_001), None);
    // Dart's int multiply wraps: 2^63 / 1000 seconds lands back in range.
    assert_eq!(date_ms(9_223_372_036_854_775), None);
    assert_eq!(date_ms(i64::MAX), Some(-1000));
}

#[test]
fn unreadable_values_read_as_absent_and_keep_the_row() {
    let catalog = Catalog::open_in_memory().unwrap();
    catalog
        .execute_batch(
            "INSERT INTO tracks (id, title, source_id, uri, duration_ms, track_number, server_added_at) \
             VALUES ('i', 't', 's', 'u', 'abc', x'01', 8640000000001)",
        )
        .unwrap();
    let rows = catalog.for_source("s").unwrap();
    assert_eq!(
        rows,
        [Row {
            id: "i".into(),
            title: "t".into(),
            uri: "u".into(),
            ..Row::default()
        }]
    );
}

#[test]
fn a_migrated_file_reads_its_columns_by_name() {
    // A v5 file upgraded in place keeps its own column order.
    let conn = Connection::open_in_memory().unwrap();
    conn.execute_batch(
        "CREATE TABLE tracks (id TEXT NOT NULL, source_id TEXT NOT NULL, title TEXT NOT NULL, \
         uri TEXT NOT NULL, artist_name TEXT, album_name TEXT, album_id TEXT, album_artist_name TEXT, \
         duration_ms INTEGER NOT NULL DEFAULT 0, track_number INTEGER, artwork_uri TEXT, \
         file_size_bytes INTEGER, file_modified_at_ms INTEGER, PRIMARY KEY (uri)); \
         INSERT INTO tracks VALUES ('i', 's', 't', 'u', 'ar', 'al', 'ai', 'aa', 5, 2, 'art', 10, 20); \
         PRAGMA user_version = 5;",
    )
    .unwrap();
    let catalog = Catalog::migrated(conn).unwrap();
    catalog
        .execute_batch("UPDATE tracks SET cue_start_ms = 1, server_added_at = 3")
        .unwrap();
    assert_eq!(
        catalog.all().unwrap(),
        [Row {
            id: "i".into(),
            title: "t".into(),
            uri: "u".into(),
            artist_name: Some("ar".into()),
            album_name: Some("al".into()),
            album_id: Some("ai".into()),
            album_artist_name: Some("aa".into()),
            duration_ms: 5,
            track_number: Some(2),
            cue_start_ms: Some(1),
            artwork_uri: Some("art".into()),
            file_size_bytes: Some(10),
            file_modified_at_ms: Some(20),
            server_added_at_ms: Some(3000),
            ..Row::default()
        }]
    );
}

#[test]
fn a_delete_refused_part_way_removes_nothing() {
    let catalog = Catalog::open_in_memory().unwrap();
    let many: Vec<NewRow> = (0..1200).map(|i| row(&format!("u{i:04}"))).collect();
    catalog.put("s", &many).unwrap();
    // The disk refuses the last row's delete, which is in the third chunk.
    catalog
        .execute_batch(
            "CREATE TRIGGER fail_delete BEFORE DELETE ON tracks WHEN OLD.uri = 'u1199' \
             BEGIN SELECT RAISE(ABORT, 'disk I/O error'); END;",
        )
        .unwrap();

    assert!(catalog.remove_not_in("s", &HashSet::new()).is_err());
    assert_eq!(catalog.count(Some("s")).unwrap(), 1200);

    let all: Vec<String> = (0..1200).map(|i| format!("u{i:04}")).collect();
    assert!(catalog.remove(&all).is_err());
    assert_eq!(catalog.count(Some("s")).unwrap(), 1200);
}

/// Found by the `catalog_file` fuzz target: a damaged schema names a column
/// in bytes that aren't UTF-8. rusqlite panics reading such a name off a
/// statement, which failed every read; the row now reads with the column's
/// value where it can be found and without it where it can't.
#[test]
fn a_column_named_in_bytes_that_are_not_utf8_reads() {
    let dir = std::env::temp_dir().join(format!("linthra_badname_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("linthra.sqlite");
    drop(Catalog::open(path.to_str().unwrap()).unwrap());
    let conn = Connection::open(&path).unwrap();
    conn.execute_batch(
        "INSERT INTO tracks (id, source_id, title, uri, track_number) \
         VALUES ('i', 's', 't', 'u', 3);",
    )
    .unwrap();
    let sql: String = conn
        .query_row(
            "SELECT sql FROM sqlite_master WHERE name = 'tracks'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    let mut damaged = sql.into_bytes();
    let at = damaged
        .windows(b"track_number".len())
        .position(|w| w == b"track_number")
        .unwrap();
    damaged[at + 9] = 0x9E;
    damaged[at + 10] = 0x98;
    conn.execute_batch("PRAGMA writable_schema = ON;").unwrap();
    conn.execute(
        "UPDATE sqlite_master SET sql = CAST(? AS TEXT) WHERE name = 'tracks'",
        [damaged],
    )
    .unwrap();
    drop(conn);

    let catalog = Catalog::open(path.to_str().unwrap()).unwrap();
    let rows = catalog.all().unwrap();
    assert_eq!(uris(&rows), ["u"]);
    assert_eq!(rows[0].title, "t");
    assert_eq!(rows[0].track_number, None);
    assert_eq!(catalog.remove_not_in("s", &HashSet::new()).unwrap(), ["u"]);
    drop(catalog);
    std::fs::remove_dir_all(&dir).unwrap();
}
