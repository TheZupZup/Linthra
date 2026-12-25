//! The offline download records for `SharedPreferencesDownloadStore`
//! (lib/data/repositories/): see `download_records`.
//!
//! Text fields cross as UTF-16 code units, so a track id comes back exactly.

use flutter_rust_bridge::frb;

use crate::download_records;
use crate::ffi::fail_safe;

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

/// One download or pre-cache as it was saved.
pub struct DownloadRecord {
    pub track_id: Vec<u16>,
    pub file_name: Option<Vec<u16>>,
    pub source_type: Option<Vec<u16>>,
    pub size_bytes: i64,
    pub cached_at_ms: Option<i64>,
    pub last_accessed_ms: Option<i64>,
    pub pinned: bool,
    pub preloaded: bool,
    pub origin: Option<Vec<u16>>,
}

/// The records a saved document holds, and whether every entry in it was
/// one (see `download_records::read`).
pub struct DownloadRecords {
    pub records: Vec<DownloadRecord>,
    pub readable: bool,
}

/// Reads a saved records document. A panic reads as a document that can't
/// be read: the store keeps it aside rather than write over it.
#[frb(sync)]
pub fn read_download_records(raw: String) -> DownloadRecords {
    fail_safe(
        || {
            let (records, readable) = download_records::read(&raw);
            DownloadRecords {
                records: records
                    .into_iter()
                    .map(|r| DownloadRecord {
                        track_id: utf16(&r.track_id),
                        file_name: r.file_name.as_deref().map(utf16),
                        source_type: r.source_type.as_deref().map(utf16),
                        size_bytes: r.size_bytes,
                        cached_at_ms: r.cached_at_ms,
                        last_accessed_ms: r.last_accessed_ms,
                        pinned: r.pinned,
                        preloaded: r.preloaded,
                        origin: r.origin.as_deref().map(utf16),
                    })
                    .collect(),
                readable,
            }
        },
        || DownloadRecords {
            records: Vec::new(),
            readable: false,
        },
    )
}
