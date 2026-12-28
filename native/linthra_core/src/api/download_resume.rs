//! How an interrupted download goes on: see `download_resume`. A rule that
//! panics has the file fetched whole, or the download fail.

use flutter_rust_bridge::frb;

use crate::download_resume::{self as core, Head, Rest};
use crate::ffi::fail_safe;

/// What an answer says about the file it carries.
pub struct DownloadHead {
    pub status: u16,
    pub etag: Option<String>,
    pub last_modified: Option<String>,
    pub content_range: Option<String>,
    pub content_encoding: Option<String>,
}

impl DownloadHead {
    fn core(self) -> Head {
        Head {
            status: self.status,
            etag: self.etag,
            last_modified: self.last_modified,
            content_range: self.content_range,
            content_encoding: self.content_encoding,
        }
    }
}

/// What names this version of the file, to ask for the rest of it later. None
/// when it can't be.
#[frb(sync)]
pub fn download_version(head: DownloadHead) -> Option<String> {
    fail_safe(|| head.core().version().map(str::to_owned), || None)
}

pub enum DownloadRest {
    Rest,
    Whole,
    AskWhole,
    Later,
    Refused,
}

/// What `head` means when the file from byte `from` was asked for.
#[frb(sync)]
pub fn download_rest(
    head: DownloadHead,
    from: i64,
    total: Option<i64>,
    version: String,
) -> DownloadRest {
    let rest = fail_safe(
        || core::rest(&head.core(), from, total, &version),
        || Rest::Refused,
    );
    match rest {
        Rest::Rest => DownloadRest::Rest,
        Rest::Whole => DownloadRest::Whole,
        Rest::AskWhole => DownloadRest::AskWhole,
        Rest::Later => DownloadRest::Later,
        Rest::Refused => DownloadRest::Refused,
    }
}

pub struct DownloadTry {
    pub tries: u32,
    pub wait_ms: u32,
}

/// The next try after `tries` in a row, the last of which brought `gained`
/// bytes. None when the download has failed.
#[frb(sync)]
pub fn next_download_try(tries: u32, gained: i64) -> Option<DownloadTry> {
    fail_safe(|| core::next_try(tries, gained), || None)
        .map(|(tries, wait_ms)| DownloadTry { tries, wait_ms })
}
