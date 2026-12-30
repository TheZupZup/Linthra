//! The music catalog: the `tracks` table in `linthra.sqlite`, the file drift
//! created and kept (lib/data/database/). The same file, schema, migrations
//! and statements, so a catalog written by any earlier release opens here
//! unchanged and an older release can still read what this one writes.
//!
//! Values read back as drift read them, apart from the values drift could
//! not read at all, where every read of the catalog failed: see [read].

mod read;

use crate::replay_gain::Gain;
use rusqlite::types::Value;
use rusqlite::{params_from_iter, Connection, OptionalExtension};

pub use read::Row;

/// The `PRAGMA user_version` this schema is. drift's `schemaVersion`.
pub const SCHEMA_VERSION: i64 = 9;

/// Keeps each `DELETE ... WHERE uri IN (...)` well under SQLite's
/// bound-parameter limit.
const DELETE_CHUNK: usize = 500;

/// The table as drift created it, at version 7. Every file then gets the
/// columns added since by [Catalog::add_column], a new one included, so a
/// file's schema is drift's plus the same `ADD COLUMN`s whatever version it
/// started from. SQLite drops the `IF NOT EXISTS` when it
/// stores the statement, so the schema reads back exactly as drift left it.
const CREATE_TABLE: &str = "CREATE TABLE IF NOT EXISTS \"tracks\" (\"id\" TEXT NOT NULL, \
\"source_id\" TEXT NOT NULL, \"title\" TEXT NOT NULL, \"uri\" TEXT NOT NULL, \
\"artist_name\" TEXT NULL, \"album_name\" TEXT NULL, \"album_id\" TEXT NULL, \
\"album_artist_name\" TEXT NULL, \"duration_ms\" INTEGER NOT NULL DEFAULT 0, \
\"track_number\" INTEGER NULL, \"cue_start_ms\" INTEGER NULL, \"cue_end_ms\" INTEGER NULL, \
\"cue_sheet_size_bytes\" INTEGER NULL, \"cue_sheet_modified_at_ms\" INTEGER NULL, \
\"artwork_uri\" TEXT NULL, \"file_size_bytes\" INTEGER NULL, \"file_modified_at_ms\" INTEGER NULL, \
\"server_added_at\" INTEGER NULL, PRIMARY KEY (\"uri\"));";

const INDEX_NAME: &str = "tracks_source_id";
const CREATE_INDEX: &str = "CREATE INDEX tracks_source_id ON tracks (source_id)";

/// The columns every insert writes, in drift's order.
const COLUMNS: [&str; 23] = [
    "id",
    "source_id",
    "title",
    "uri",
    "artist_name",
    "album_name",
    "album_id",
    "album_artist_name",
    "duration_ms",
    "track_number",
    "cue_start_ms",
    "cue_end_ms",
    "cue_sheet_size_bytes",
    "cue_sheet_modified_at_ms",
    "artwork_uri",
    "file_size_bytes",
    "file_modified_at_ms",
    "server_added_at",
    "disc_number",
    "track_gain_db",
    "track_peak",
    "album_gain_db",
    "album_peak",
];

/// The columns added since drift's last schema (version 7), in order.
const ADDED: [(&str, &str); 5] = [
    ("disc_number", "INTEGER"),
    ("track_gain_db", "REAL"),
    ("track_peak", "REAL"),
    ("album_gain_db", "REAL"),
    ("album_peak", "REAL"),
];

/// One track to store, as the repository hands it over.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct NewRow {
    pub id: String,
    pub title: String,
    pub uri: String,
    pub artist_name: Option<String>,
    pub album_name: Option<String>,
    pub album_id: Option<String>,
    pub album_artist_name: Option<String>,
    pub duration_ms: i64,
    pub track_number: Option<i64>,
    pub cue_start_ms: Option<i64>,
    pub cue_end_ms: Option<i64>,
    pub cue_sheet_size_bytes: Option<i64>,
    pub cue_sheet_modified_at_ms: Option<i64>,
    pub artwork_uri: Option<String>,
    pub file_size_bytes: Option<i64>,
    pub file_modified_at_ms: Option<i64>,
    /// Milliseconds since the epoch; stored as whole seconds, truncated
    /// toward zero, as drift stored a `DateTime`.
    pub server_added_at_ms: Option<i64>,
    /// The 1-based disc of a multi-disc release; none when unknown.
    pub disc_number: Option<i64>,
    pub gain: Gain,
}

impl NewRow {
    fn values(&self, source_id: &str) -> [Value; 23] {
        fn text(v: &Option<String>) -> Value {
            v.clone().map_or(Value::Null, Value::Text)
        }
        fn int(v: Option<i64>) -> Value {
            v.map_or(Value::Null, Value::Integer)
        }
        fn real(v: Option<f64>) -> Value {
            v.map_or(Value::Null, Value::Real)
        }
        [
            Value::Text(self.id.clone()),
            Value::Text(source_id.to_string()),
            Value::Text(self.title.clone()),
            Value::Text(self.uri.clone()),
            text(&self.artist_name),
            text(&self.album_name),
            text(&self.album_id),
            text(&self.album_artist_name),
            Value::Integer(self.duration_ms),
            int(self.track_number),
            int(self.cue_start_ms),
            int(self.cue_end_ms),
            int(self.cue_sheet_size_bytes),
            int(self.cue_sheet_modified_at_ms),
            text(&self.artwork_uri),
            int(self.file_size_bytes),
            int(self.file_modified_at_ms),
            int(self.server_added_at_ms.map(|ms| ms / 1000)),
            int(self.disc_number),
            real(self.gain.track_gain_db),
            real(self.gain.track_peak),
            real(self.gain.album_gain_db),
            real(self.gain.album_peak),
        ]
    }
}

pub type Result<T> = rusqlite::Result<T>;

/// An open catalog, migrated to [SCHEMA_VERSION].
pub struct Catalog {
    conn: Connection,
}

impl Catalog {
    /// Opens (creating if need be) the catalog file at `path` and brings it
    /// up to [SCHEMA_VERSION].
    pub fn open(path: &str) -> Result<Catalog> {
        Self::migrated(Connection::open(path)?)
    }

    /// A catalog that lives in memory, for tests.
    pub fn open_in_memory() -> Result<Catalog> {
        Self::migrated(Connection::open_in_memory()?)
    }

    fn migrated(conn: Connection) -> Result<Catalog> {
        let catalog = Catalog { conn };
        catalog.migrate()?;
        Ok(catalog)
    }

    /// Runs a statement as given. Tests use it to stage a file or a fault.
    pub fn execute_batch(&self, sql: &str) -> Result<()> {
        self.conn.execute_batch(sql)
    }

    /// The connection underneath, for the tests that dump a file.
    #[cfg(test)]
    pub(crate) fn connection(&self) -> &Connection {
        &self.conn
    }

    /// drift's migration: create on a file with no version, upgrade from an
    /// older one, and record [SCHEMA_VERSION] whenever the file said anything
    /// else (a newer version included, as drift did).
    ///
    /// Unlike drift, it all runs in one transaction, so a launch cut off part
    /// way leaves the file as it was. Each step still checks for what it
    /// adds, for the files drift left half migrated.
    fn migrate(&self) -> Result<()> {
        let from: i64 = self
            .conn
            .query_row("PRAGMA user_version", [], |row| row.get(0))?;
        // A file already at this version still gets a column it lacks: a
        // file can claim a version without the shape (the version was
        // written by a release that never added it), and every insert
        // names the column.
        if from == SCHEMA_VERSION && self.has_all_added()? {
            return Ok(());
        }
        let tx = self.conn.unchecked_transaction()?;
        if from == 0 {
            if !self.schema_has("tracks")? {
                self.conn.execute_batch(CREATE_TABLE)?;
            }
            if !self.schema_has(INDEX_NAME)? {
                self.conn.execute_batch(CREATE_INDEX)?;
            }
        } else {
            self.upgrade(from)?;
        }
        self.add_since_drift()?;
        self.conn
            .execute_batch(&format!("PRAGMA user_version = {SCHEMA_VERSION}"))?;
        tx.commit()
    }

    fn upgrade(&self, from: i64) -> Result<()> {
        if from < 2 {
            // Rebuilt from the current definition, which already has every
            // later column, so the add-column steps below skip a v1 file.
            self.conn
                .execute_batch("ALTER TABLE tracks RENAME TO tracks_legacy_v1;")?;
            self.conn.execute_batch(CREATE_TABLE)?;
            self.conn.execute_batch(
                "INSERT OR REPLACE INTO tracks \
                 (id, source_id, title, uri, artist_name, album_name, \
                 duration_ms, track_number, artwork_uri) \
                 SELECT id, source_id, title, uri, artist_name, album_name, \
                 duration_ms, track_number, artwork_uri FROM tracks_legacy_v1;",
            )?;
            self.conn.execute_batch("DROP TABLE tracks_legacy_v1;")?;
        } else if from < 3 {
            self.add_column("album_id", "TEXT")?;
            self.add_column("album_artist_name", "TEXT")?;
        }
        if from < 4 && !self.index_exists()? {
            self.conn.execute_batch(CREATE_INDEX)?;
        }
        if (2..5).contains(&from) {
            self.add_column("file_size_bytes", "INTEGER")?;
            self.add_column("file_modified_at_ms", "INTEGER")?;
        }
        if (2..6).contains(&from) {
            self.add_column("server_added_at", "INTEGER")?;
        }
        if (2..7).contains(&from) {
            self.add_column("cue_start_ms", "INTEGER")?;
            self.add_column("cue_end_ms", "INTEGER")?;
            self.add_column("cue_sheet_size_bytes", "INTEGER")?;
            self.add_column("cue_sheet_modified_at_ms", "INTEGER")?;
        }
        Ok(())
    }

    /// Adds the columns drift's last schema lacks. Existing rows read them as
    /// none until their source is read again.
    fn add_since_drift(&self) -> Result<()> {
        for (name, kind) in ADDED {
            self.add_column(name, kind)?;
        }
        Ok(())
    }

    fn has_all_added(&self) -> Result<bool> {
        for (name, _) in ADDED {
            if !self.has_column(name)? {
                return Ok(false);
            }
        }
        Ok(true)
    }

    /// Whether the file already has a table, index or other schema entry
    /// called `name`.
    fn schema_has(&self, name: &str) -> Result<bool> {
        self.conn
            .query_row(
                "SELECT 1 FROM sqlite_master WHERE name = ?;",
                [name],
                |_| Ok(()),
            )
            .optional()
            .map(|found| found.is_some())
    }

    fn index_exists(&self) -> Result<bool> {
        self.conn
            .query_row(
                "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?;",
                [INDEX_NAME],
                |_| Ok(()),
            )
            .optional()
            .map(|found| found.is_some())
    }

    /// Adds a nullable column unless the file already has it: a file can
    /// report a lower version than the shape it has (an older release
    /// recorded its own version on the way in, or an upgrade stopped before
    /// the version was written), and a second `ADD COLUMN` is an error.
    fn add_column(&self, name: &str, kind: &str) -> Result<()> {
        if !self.has_column(name)? {
            self.conn.execute_batch(&format!(
                "ALTER TABLE \"tracks\" ADD COLUMN \"{name}\" {kind} NULL;"
            ))?;
        }
        Ok(())
    }

    /// Whether `tracks` has a column called `name`. Names are compared as
    /// bytes: a damaged schema can name another column in bytes that aren't
    /// UTF-8, and that must not stop the file from opening.
    fn has_column(&self, name: &str) -> Result<bool> {
        let mut info = self.conn.prepare("PRAGMA table_info(tracks);")?;
        let mut rows = info.query([])?;
        while let Some(row) = rows.next()? {
            if row.get_ref("name")?.as_bytes().ok() == Some(name.as_bytes()) {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Every row, in the table's own order.
    pub fn all(&self) -> Result<Vec<Row>> {
        self.rows("SELECT * FROM \"tracks\";", &[])
    }

    /// The rows of one source, off the `source_id` index.
    pub fn for_source(&self, source_id: &str) -> Result<Vec<Row>> {
        self.rows(
            "SELECT * FROM \"tracks\" WHERE \"source_id\" = ?;",
            &[Value::Text(source_id.to_string())],
        )
    }

    pub fn by_uri(&self, uri: &str) -> Result<Option<Row>> {
        Ok(self
            .rows(
                "SELECT * FROM \"tracks\" WHERE \"uri\" = ?;",
                &[Value::Text(uri.to_string())],
            )?
            .into_iter()
            .next())
    }

    fn rows(&self, sql: &str, args: &[Value]) -> Result<Vec<Row>> {
        let columns = read::Columns::of(&self.conn)?;
        let mut statement = self.conn.prepare(sql)?;
        let rows = statement
            .query_map(params_from_iter(args), |row| Ok(columns.read(row)))?
            .collect();
        rows
    }

    /// Replaces `source_id`'s rows with `rows` in one transaction, so a
    /// reader never sees the source with its old rows gone and the new ones
    /// not yet in.
    pub fn replace_source(&self, source_id: &str, rows: &[NewRow]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        self.conn.execute(
            "DELETE FROM \"tracks\" WHERE \"source_id\" = ?;",
            [source_id],
        )?;
        self.insert(source_id, rows)?;
        tx.commit()
    }

    /// Inserts or replaces `rows` by uri, deleting nothing, in one
    /// transaction. A uri seen twice keeps its last row.
    pub fn put(&self, source_id: &str, rows: &[NewRow]) -> Result<()> {
        if rows.is_empty() {
            return Ok(());
        }
        let tx = self.conn.unchecked_transaction()?;
        self.insert(source_id, rows)?;
        tx.commit()
    }

    /// Writes `rows` over those with the same uri. A row that already says
    /// the same isn't written: a sync goes over the whole library again, and
    /// most of it never changed.
    fn insert(&self, source_id: &str, rows: &[NewRow]) -> Result<()> {
        if rows.is_empty() {
            return Ok(());
        }
        let quoted: Vec<String> = COLUMNS.iter().map(|c| format!("\"{c}\"")).collect();
        let of = |table: &str| {
            let columns: Vec<String> = quoted.iter().map(|c| format!("{table}.{c}")).collect();
            columns.join(", ")
        };
        let sql = format!(
            "INSERT INTO \"tracks\" ({columns}) VALUES ({values}) \
             ON CONFLICT (\"uri\") DO UPDATE SET ({columns}) = ({new}) \
             WHERE ({old}) IS NOT ({new})",
            columns = quoted.join(", "),
            values = vec!["?"; COLUMNS.len()].join(", "),
            new = of("excluded"),
            old = of("\"tracks\""),
        );
        let mut statement = self.conn.prepare(&sql)?;
        for row in rows {
            statement.execute(params_from_iter(row.values(source_id)))?;
        }
        Ok(())
    }

    /// Deletes `source_id`'s rows whose uri is not in `keep`, in one
    /// transaction, and returns the uris it deleted in the table's order.
    pub fn remove_not_in(
        &self,
        source_id: &str,
        keep: &std::collections::HashSet<String>,
    ) -> Result<Vec<String>> {
        let tx = self.conn.unchecked_transaction()?;
        let stale: Vec<String> = {
            let mut statement = self.conn.prepare(
                "SELECT \"tracks\".\"uri\" AS \"tracks.uri\" FROM \"tracks\" \
                 WHERE \"tracks\".\"source_id\" = ?;",
            )?;
            let uris = statement
                .query_map([source_id], |row| Ok(read::text_at(row, 0)))?
                .collect::<Result<Vec<String>>>()?;
            uris.into_iter().filter(|uri| !keep.contains(uri)).collect()
        };
        for chunk in stale.chunks(DELETE_CHUNK) {
            let sql = format!(
                "DELETE FROM \"tracks\" WHERE \"source_id\" = ? AND \"uri\" IN ({});",
                vec!["?"; chunk.len()].join(", ")
            );
            let args = std::iter::once(source_id).chain(chunk.iter().map(String::as_str));
            self.conn.execute(&sql, params_from_iter(args))?;
        }
        tx.commit()?;
        Ok(stale)
    }

    /// A `COUNT(*)`, of one source or of everything.
    pub fn count(&self, source_id: Option<&str>) -> Result<i64> {
        match source_id {
            None => self
                .conn
                .query_row("SELECT COUNT(*) AS \"c0\" FROM \"tracks\";", [], |row| {
                    row.get(0)
                }),
            Some(source_id) => self.conn.query_row(
                "SELECT COUNT(*) AS \"c0\" FROM \"tracks\" WHERE \"tracks\".\"source_id\" = ?;",
                [source_id],
                |row| row.get(0),
            ),
        }
    }

    /// Deletes the rows of `uris`, in chunks and in one transaction. drift
    /// sent one statement with a parameter per uri, which SQLite refused
    /// past its parameter limit.
    pub fn remove(&self, uris: &[String]) -> Result<()> {
        if uris.is_empty() {
            return Ok(());
        }
        let tx = self.conn.unchecked_transaction()?;
        for chunk in uris.chunks(DELETE_CHUNK) {
            let sql = format!(
                "DELETE FROM \"tracks\" WHERE \"uri\" IN ({});",
                vec!["?"; chunk.len()].join(", ")
            );
            self.conn.execute(&sql, params_from_iter(chunk))?;
        }
        tx.commit()
    }
}

#[cfg(test)]
mod tests;

#[cfg(test)]
mod migration_tests;
