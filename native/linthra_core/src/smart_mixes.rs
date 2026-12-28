//! Which songs each smart mix holds, and in what order.
//!
//! A mix is picked from what the device knows of each song (hearted,
//! downloaded, when it was added, how it was played), never from a server.
//! A mix the user filled by hand (favorites, downloads) holds everything they
//! put in it, in catalog order. The others are a ranking over the whole
//! library, so they stop at [`MIX_LIMIT`].

use std::cmp::Reverse;

use crate::queue_edits::shuffle_in_place;

/// The most songs a ranked or random mix holds.
pub const MIX_LIMIT: usize = 100;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MixKind {
    RecentlyAdded,
    RecentlyPlayed,
    MostPlayed,
    Favorites,
    Downloaded,
    Random,
    NeverPlayed,
}

/// What the mixes know of a song.
#[derive(Clone, Debug, Default)]
pub struct MixSong {
    pub favorite: bool,
    pub downloaded: bool,
    /// When it was added to the library, when that is known.
    pub added_micros: Option<i64>,
    /// How many times it was played to its end.
    pub plays: u32,
    /// When it last was, `None` for a song never played.
    pub played_micros: Option<i64>,
}

/// The songs of `kind`, as positions in `songs`. Songs that rank the same
/// keep the catalog's order. `seed` drives the random mix.
pub fn mix(kind: MixKind, songs: &[MixSong], seed: u64) -> Vec<usize> {
    let those = |keep: fn(&MixSong) -> bool| -> Vec<usize> {
        (0..songs.len()).filter(|&i| keep(&songs[i])).collect()
    };
    let mut picked = match kind {
        MixKind::Favorites => return those(|s| s.favorite),
        MixKind::Downloaded => return those(|s| s.downloaded),
        MixKind::NeverPlayed => those(|s| s.played_micros.is_none()),
        MixKind::RecentlyPlayed | MixKind::MostPlayed => those(|s| s.played_micros.is_some()),
        MixKind::RecentlyAdded | MixKind::Random => (0..songs.len()).collect(),
    };
    match kind {
        // A song whose date is unknown comes after every dated one.
        MixKind::RecentlyAdded => picked.sort_by_key(|&i| Reverse(songs[i].added_micros)),
        MixKind::RecentlyPlayed => picked.sort_by_key(|&i| Reverse(songs[i].played_micros)),
        MixKind::MostPlayed => {
            picked.sort_by_key(|&i| Reverse((songs[i].plays, songs[i].played_micros)))
        }
        MixKind::Random => shuffle_in_place(&mut picked, seed),
        MixKind::Favorites | MixKind::Downloaded | MixKind::NeverPlayed => {}
    }
    picked.truncate(MIX_LIMIT);
    picked
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL: [MixKind; 7] = [
        MixKind::RecentlyAdded,
        MixKind::RecentlyPlayed,
        MixKind::MostPlayed,
        MixKind::Favorites,
        MixKind::Downloaded,
        MixKind::Random,
        MixKind::NeverPlayed,
    ];

    fn added(micros: Option<i64>) -> MixSong {
        MixSong {
            added_micros: micros,
            ..MixSong::default()
        }
    }

    fn played(plays: u32, micros: i64) -> MixSong {
        MixSong {
            plays,
            played_micros: Some(micros),
            ..MixSong::default()
        }
    }

    #[test]
    fn recently_added_is_newest_first_with_unknown_dates_last() {
        let songs = [
            added(None),
            added(Some(10)),
            added(Some(30)),
            added(Some(-5)),
            added(Some(30)),
            added(None),
        ];
        assert_eq!(
            mix(MixKind::RecentlyAdded, &songs, 0),
            vec![2, 4, 1, 3, 0, 5]
        );
    }

    #[test]
    fn played_mixes_leave_out_what_was_never_played() {
        let songs = [
            played(5, 10),
            played(1, 30),
            MixSong::default(),
            played(5, 20),
        ];
        assert_eq!(mix(MixKind::RecentlyPlayed, &songs, 0), vec![1, 3, 0]);
        // The same count: the one heard last comes first.
        assert_eq!(mix(MixKind::MostPlayed, &songs, 0), vec![3, 0, 1]);
        assert_eq!(mix(MixKind::NeverPlayed, &songs, 0), vec![2]);
    }

    #[test]
    fn hearted_and_downloaded_songs_are_all_there_in_catalog_order() {
        let songs: Vec<MixSong> = (0..3 * MIX_LIMIT)
            .map(|i| MixSong {
                favorite: i % 3 != 0,
                downloaded: i % 3 == 0,
                ..MixSong::default()
            })
            .collect();
        let hearted = mix(MixKind::Favorites, &songs, 0);
        assert_eq!(hearted.len(), 2 * MIX_LIMIT);
        assert!(hearted.is_sorted() && hearted.iter().all(|i| i % 3 != 0));
        let downloaded = mix(MixKind::Downloaded, &songs, 0);
        assert_eq!(
            downloaded,
            (0..songs.len()).step_by(3).collect::<Vec<usize>>()
        );
    }

    #[test]
    fn a_ranked_mix_stops_at_the_limit_with_the_best_ones() {
        let count = MIX_LIMIT + 50;
        let songs: Vec<MixSong> = (0..count)
            .map(|i| MixSong {
                added_micros: Some(i as i64),
                ..played(i as u32 + 1, i as i64)
            })
            .collect();
        let best: Vec<usize> = (50..count).rev().collect();
        for kind in [
            MixKind::RecentlyAdded,
            MixKind::RecentlyPlayed,
            MixKind::MostPlayed,
        ] {
            assert_eq!(mix(kind, &songs, 0), best, "{kind:?}");
        }
        let unplayed = vec![MixSong::default(); count];
        assert_eq!(
            mix(MixKind::NeverPlayed, &unplayed, 0),
            (0..MIX_LIMIT).collect::<Vec<usize>>()
        );
    }

    #[test]
    fn the_random_mix_draws_from_the_whole_library_without_repeats() {
        let songs = vec![MixSong::default(); 10 * MIX_LIMIT];
        let first = mix(MixKind::Random, &songs, 1);
        assert_eq!(first.len(), MIX_LIMIT);
        assert!(first.iter().any(|&i| i >= MIX_LIMIT));
        let mut once = first.clone();
        once.sort_unstable();
        once.dedup();
        assert_eq!(once.len(), MIX_LIMIT);
        assert_eq!(first, mix(MixKind::Random, &songs, 1));
        assert_ne!(first, mix(MixKind::Random, &songs, 2));
    }

    #[test]
    fn an_empty_library_makes_empty_mixes() {
        for kind in ALL {
            assert!(mix(kind, &[], 7).is_empty(), "{kind:?}");
        }
    }
}
