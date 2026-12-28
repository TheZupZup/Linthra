//! The smart mixes, for `lib/features/smart_mixes/`: see
//! `crate::smart_mixes`.

use flutter_rust_bridge::frb;

use super::library::Positions;
use crate::ffi::fail_safe;
use crate::smart_mixes as rules;

/// The mixes, in the order the screen lists them. The names are part of each
/// mix's route.
pub enum MixKind {
    RecentlyAdded,
    RecentlyPlayed,
    MostPlayed,
    Favorites,
    Downloaded,
    Random,
    NeverPlayed,
}

/// What the device knows of a song.
pub struct MixSong {
    pub favorite: bool,
    pub downloaded: bool,
    pub added_micros: Option<i64>,
    pub plays: u32,
    /// `None` for a song never played.
    pub played_micros: Option<i64>,
}

/// The songs of each of `kinds`, as positions in `songs`. `seed` drives the
/// random mix. A panic answers with empty mixes.
#[frb(sync)]
pub fn smart_mixes(kinds: Vec<MixKind>, songs: Vec<MixSong>, seed: u32) -> Vec<Positions> {
    let count = kinds.len();
    fail_safe(
        || {
            let songs: Vec<rules::MixSong> = songs
                .into_iter()
                .map(|s| rules::MixSong {
                    favorite: s.favorite,
                    downloaded: s.downloaded,
                    added_micros: s.added_micros,
                    plays: s.plays,
                    played_micros: s.played_micros,
                })
                .collect();
            kinds
                .iter()
                .map(|kind| {
                    let kind = match kind {
                        MixKind::RecentlyAdded => rules::MixKind::RecentlyAdded,
                        MixKind::RecentlyPlayed => rules::MixKind::RecentlyPlayed,
                        MixKind::MostPlayed => rules::MixKind::MostPlayed,
                        MixKind::Favorites => rules::MixKind::Favorites,
                        MixKind::Downloaded => rules::MixKind::Downloaded,
                        MixKind::Random => rules::MixKind::Random,
                        MixKind::NeverPlayed => rules::MixKind::NeverPlayed,
                    };
                    Positions {
                        positions: rules::mix(kind, &songs, seed.into())
                            .into_iter()
                            .map(|i| i as u32)
                            .collect(),
                    }
                })
                .collect()
        },
        || {
            (0..count)
                .map(|_| Positions {
                    positions: Vec::new(),
                })
                .collect()
        },
    )
}
