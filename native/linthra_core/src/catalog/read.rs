//! A stored row read back the way drift read it.
//!
//! Text has one leading byte order mark dropped (the `utf8.decode` drift's
//! SQLite binding ran), and a blob in a text column reads as Dart prints a
//! byte list (`[1, 2, 255]`). A whole number read from text follows Dart's
//! `int.parse` (surrounding whitespace, a sign, `0x` hex), from a real it is
//! truncated and clamped, as `toInt` does. A date is whole seconds, read back
//! as milliseconds.
//!
//! drift threw on the values it could not read, which failed every read of
//! the catalog until the file was wiped: a whole number that does not parse,
//! a blob or an infinity in a number column, a date outside what Dart's
//! `DateTime` holds, or text that is not UTF-8. Here such a value reads as
//! absent (a duration as zero) and malformed UTF-8 as U+FFFD, and the rest
//! of the row reads as usual.

use rusqlite::types::ValueRef;
use rusqlite::Connection;

use crate::dart_num::{double_to_string, int_try_parse, to_int};
use crate::dart_str::trim;
use crate::replay_gain::Gain;

/// The largest distance from the epoch, in milliseconds, a Dart `DateTime`
/// holds.
const MAX_DATE_MS: i64 = 8_640_000_000_000_000;

/// One stored track.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Row {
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
    pub server_added_at_ms: Option<i64>,
    pub disc_number: Option<i64>,
    pub gain: Gain,
}

/// Where each column of `SELECT * FROM tracks` sits, by name: a file
/// migrated from an older schema has its columns in another order.
pub(super) struct Columns {
    names: Vec<String>,
}

impl Columns {
    /// The table's columns in their order, as `PRAGMA table_info` lists them.
    /// Read from the pragma's rows rather than from a statement's column
    /// names, which rusqlite panics on when a damaged schema names a column
    /// in bytes that aren't UTF-8.
    pub(super) fn of(conn: &Connection) -> rusqlite::Result<Columns> {
        let mut info = conn.prepare("PRAGMA table_info(tracks);")?;
        let names = info
            .query_map([], |row| Ok(row.get_ref(1).ok().and_then(text)))?
            .map(|name| name.map(Option::unwrap_or_default))
            .collect::<rusqlite::Result<Vec<String>>>()?;
        Ok(Columns { names })
    }

    fn at(&self, name: &str) -> Option<usize> {
        self.names.iter().position(|n| n == name)
    }

    fn value<'r>(&self, row: &'r rusqlite::Row<'_>, name: &str) -> Option<ValueRef<'r>> {
        row.get_ref(self.at(name)?).ok()
    }

    fn text(&self, row: &rusqlite::Row<'_>, name: &str) -> Option<String> {
        self.value(row, name).and_then(text)
    }

    fn int(&self, row: &rusqlite::Row<'_>, name: &str) -> Option<i64> {
        self.value(row, name).and_then(int)
    }

    fn real(&self, row: &rusqlite::Row<'_>, name: &str) -> Option<f64> {
        match self.value(row, name)? {
            ValueRef::Real(f) => Some(f),
            ValueRef::Integer(i) => Some(i as f64),
            _ => None,
        }
    }

    pub(super) fn read(&self, row: &rusqlite::Row<'_>) -> Row {
        Row {
            id: self.text(row, "id").unwrap_or_default(),
            title: self.text(row, "title").unwrap_or_default(),
            uri: self.text(row, "uri").unwrap_or_default(),
            artist_name: self.text(row, "artist_name"),
            album_name: self.text(row, "album_name"),
            album_id: self.text(row, "album_id"),
            album_artist_name: self.text(row, "album_artist_name"),
            duration_ms: self.int(row, "duration_ms").unwrap_or(0),
            track_number: self.int(row, "track_number"),
            cue_start_ms: self.int(row, "cue_start_ms"),
            cue_end_ms: self.int(row, "cue_end_ms"),
            cue_sheet_size_bytes: self.int(row, "cue_sheet_size_bytes"),
            cue_sheet_modified_at_ms: self.int(row, "cue_sheet_modified_at_ms"),
            artwork_uri: self.text(row, "artwork_uri"),
            file_size_bytes: self.int(row, "file_size_bytes"),
            file_modified_at_ms: self.int(row, "file_modified_at_ms"),
            server_added_at_ms: self.int(row, "server_added_at").and_then(date_ms),
            disc_number: self.int(row, "disc_number"),
            gain: Gain {
                track_gain_db: self.real(row, "track_gain_db"),
                track_peak: self.real(row, "track_peak"),
                album_gain_db: self.real(row, "album_gain_db"),
                album_peak: self.real(row, "album_peak"),
            }
            .plausible(),
        }
    }
}

/// The text in column `index` of `row`, empty when there is none.
pub(super) fn text_at(row: &rusqlite::Row<'_>, index: usize) -> String {
    row.get_ref(index).ok().and_then(text).unwrap_or_default()
}

/// A text column's value: drift's `toString()` of whatever SQLite holds.
pub(super) fn text(value: ValueRef<'_>) -> Option<String> {
    match value {
        ValueRef::Null => None,
        ValueRef::Text(bytes) => {
            let text = String::from_utf8_lossy(bytes);
            Some(text.strip_prefix('\u{FEFF}').unwrap_or(&text).to_string())
        }
        ValueRef::Integer(i) => Some(i.to_string()),
        ValueRef::Real(f) => Some(double_to_string(f)),
        ValueRef::Blob(bytes) => Some(format!(
            "[{}]",
            bytes
                .iter()
                .map(u8::to_string)
                .collect::<Vec<_>>()
                .join(", ")
        )),
    }
}

/// A number column's value, as drift read an `int`.
pub(super) fn int(value: ValueRef<'_>) -> Option<i64> {
    match value {
        ValueRef::Integer(i) => Some(i),
        ValueRef::Real(f) => to_int(f),
        ValueRef::Text(bytes) => int_try_parse(trim(&String::from_utf8_lossy(bytes))),
        ValueRef::Null | ValueRef::Blob(_) => None,
    }
}

/// Stored seconds as milliseconds, wrapping as Dart's `seconds * 1000` does,
/// or None outside what a `DateTime` holds.
pub(super) fn date_ms(seconds: i64) -> Option<i64> {
    let ms = seconds.wrapping_mul(1000);
    (-MAX_DATE_MS..=MAX_DATE_MS).contains(&ms).then_some(ms)
}
