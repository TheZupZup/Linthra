//! The playlist rules screens ask for before an edit: what adding songs
//! would do, and where a song shown is (see `playlists`). The playlists
//! themselves are in `playlist_book`. Songs cross as UTF-16 code units,
//! exactly as Dart has them.
//!
//! A panic decides nothing: nothing is added or moved, and the app goes on.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::playlists::{self, Source};

pub enum PlSource {
    Local,
    Jellyfin,
    Subsonic,
}

impl PlSource {
    pub(crate) fn core(&self) -> Source {
        match self {
            PlSource::Local => Source::Local,
            PlSource::Jellyfin => Source::Jellyfin,
            PlSource::Subsonic => Source::Subsonic,
        }
    }

    pub(crate) fn of(source: Source) -> Self {
        match source {
            Source::Local => PlSource::Local,
            Source::Jellyfin => PlSource::Jellyfin,
            Source::Subsonic => PlSource::Subsonic,
        }
    }
}

/// What adding songs to a playlist would do, as positions in the offered
/// list (see `playlists::plan_add`). No song crosses back.
pub struct PlAddPlan {
    pub addable: Vec<u32>,
    pub added: Vec<u32>,
}

fn positions(at: Vec<usize>) -> Vec<u32> {
    at.into_iter()
        .map(|i| u32::try_from(i).unwrap_or(u32::MAX))
        .collect()
}

/// What adding `offered` to a playlist of `source` holding `songs` would
/// do. A panic adds nothing, so nothing is written.
#[frb(sync)]
pub fn playlist_add_plan(
    source: PlSource,
    songs: Vec<Vec<u16>>,
    offered: Vec<Vec<u16>>,
) -> PlAddPlan {
    fail_safe(
        || {
            let plan = playlists::plan_add(source.core(), &songs, &offered);
            PlAddPlan {
                addable: positions(plan.addable),
                added: positions(plan.added),
            }
        },
        || PlAddPlan {
            addable: Vec::new(),
            added: Vec::new(),
        },
    )
}

/// Whether a playlist of `source` takes any of `offered` (see
/// `playlists::accepts`). A panic answers no: a drop then writes nothing.
#[frb(sync)]
pub fn playlist_accepts(source: PlSource, offered: Vec<Vec<u16>>) -> bool {
    fail_safe(|| playlists::accepts(source.core(), &offered), || false)
}

/// `stored` with the song shown at `from` moved to `to` (see
/// `playlists::with_move`). A panic moves nothing.
#[frb(sync)]
pub fn playlist_with_move(
    stored: Vec<Vec<u16>>,
    shown: Vec<Vec<u16>>,
    from: i64,
    to: i64,
) -> Option<Vec<Vec<u16>>> {
    fail_safe(|| playlists::with_move(&stored, &shown, from, to), || None)
}

/// Where in `songs` the song shown at `index` (in `shown`) is: the same
/// copy of it, the last when there are fewer, or -1. A panic finds none.
#[frb(sync)]
pub fn playlist_index_of_shown(songs: Vec<Vec<u16>>, shown: Vec<Vec<u16>>, index: u32) -> i64 {
    fail_safe(
        || {
            let i = usize::try_from(index).unwrap_or(usize::MAX);
            shown
                .get(i)
                .and_then(|song| {
                    playlists::index_of_copy(&songs, song, playlists::copies_before(&shown, i))
                })
                .map_or(-1, |at| i64::try_from(at).unwrap_or(-1))
        },
        || -1,
    )
}
