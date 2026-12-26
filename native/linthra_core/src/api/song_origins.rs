//! The song origin rules (`song_origins`) for `SongOrigins` and its users
//! (lib/core/services/song_origins.dart): playlist entries, play history
//! and the settling of older references. Every call takes a whole list, so
//! a large playlist or history crosses once, not once per song. Uris and
//! origins cross as UTF-16 code units, exactly as Dart has them.
//!
//! A panic never hands a reference to the wrong origin: what is shown
//! counts nothing bound, what is recorded matches no origin, and nothing is
//! settled or saved.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::playlists::Key;
use crate::song_origins::{self, Origins, Scheme, Session, State, NO_ORIGIN};

/// A provider whose references are bound to an origin.
pub enum SongScheme {
    Subsonic,
    Plex,
}

impl SongScheme {
    fn core(&self) -> Scheme {
        match self {
            SongScheme::Subsonic => Scheme::Subsonic,
            SongScheme::Plex => Scheme::Plex,
        }
    }

    fn of(scheme: Scheme) -> Self {
        match scheme {
            Scheme::Subsonic => SongScheme::Subsonic,
            Scheme::Plex => SongScheme::Plex,
        }
    }
}

/// What one bound scheme answers now (see `song_origins::State`).
pub struct SongOriginState {
    pub binds: bool,
    pub current: Option<Vec<u16>>,
    pub legacy: Option<Vec<u16>>,
}

/// What every bound scheme answers now.
pub struct SongOriginView {
    pub subsonic: SongOriginState,
    pub plex: SongOriginState,
}

fn state(s: SongOriginState) -> State {
    State {
        binds: s.binds,
        current: s.current,
        legacy: s.legacy,
    }
}

pub(crate) fn origins(view: SongOriginView) -> Origins {
    Origins {
        states: [state(view.subsonic), state(view.plex)],
    }
}

/// One entry of a stored map: a song's recorded origin by uri, or a
/// settled origin by scheme key.
pub struct SongOriginEntry {
    pub key: Vec<u16>,
    pub origin: Vec<u16>,
}

fn positions(at: impl Iterator<Item = usize>) -> Vec<u32> {
    at.map(|i| u32::try_from(i).unwrap_or(u32::MAX)).collect()
}

/// The positions of `uris` whose references count now, each recorded with
/// its origin in `recorded` (a device playlist's entry origins), or saved
/// before origins were recorded when it has none there.
#[frb(sync)]
pub fn song_refs_here(
    view: SongOriginView,
    uris: Vec<Vec<u16>>,
    recorded: Vec<SongOriginEntry>,
) -> Vec<u32> {
    fail_safe(
        || {
            let origins = origins(view);
            let recorded: std::collections::HashMap<&[u16], &[u16]> = recorded
                .iter()
                .map(|e| (e.key.as_slice(), e.origin.as_slice()))
                .collect();
            positions(uris.iter().enumerate().filter_map(|(i, uri)| {
                let origin = recorded.get(uri.as_slice()).copied();
                origins.matches(uri, origin).then_some(i)
            }))
        },
        Vec::new,
    )
}

/// The positions of `uris` whose references count now, every one recorded
/// with `origin` (a synced playlist's songs are its account's).
#[frb(sync)]
pub fn song_refs_here_from(
    view: SongOriginView,
    uris: Vec<Vec<u16>>,
    origin: Option<Vec<u16>>,
) -> Vec<u32> {
    fail_safe(
        || {
            let origins = origins(view);
            positions(
                uris.iter()
                    .enumerate()
                    .filter(|(_, uri)| origins.matches(uri, origin.as_deref()))
                    .map(|(i, _)| i),
            )
        },
        Vec::new,
    )
}

/// What a new reference to each of `uris` records: none when it isn't
/// bound, the origin signed in now, or the empty origin while signed out.
#[frb(sync)]
pub fn song_origins_to_record(view: SongOriginView, uris: Vec<Vec<u16>>) -> Vec<Option<Vec<u16>>> {
    let count = uris.len();
    fail_safe(
        || {
            let origins = origins(view);
            uris.iter()
                .map(|uri| origins.to_record(uri).map(<[u16]>::to_vec))
                .collect()
        },
        // Recorded as made while signed out: matches no origin, ever.
        || vec![Some(NO_ORIGIN.to_vec()); count],
    )
}

/// The positions of `uris` whose references record where they were made.
#[frb(sync)]
pub fn song_refs_bound(view: SongOriginView, uris: Vec<Vec<u16>>) -> Vec<u32> {
    let count = uris.len();
    fail_safe(
        || {
            let origins = origins(view);
            positions(
                uris.iter()
                    .enumerate()
                    .filter(|(_, uri)| origins.binds(uri))
                    .map(|(i, _)| i),
            )
        },
        || positions(0..count),
    )
}

/// The play-history key a play of `uri` finished now counts under, none
/// when it counts for nobody.
#[frb(sync)]
pub fn song_history_key_to_record(view: SongOriginView, uri: Vec<u16>) -> Option<Vec<u16>> {
    fail_safe(|| origins(view).history_key_to_record(&uri), || None)
}

/// The stored play-history keys whose plays count now (positions in the
/// keys handed in), and where each one's uri ends.
pub struct SongHistoryHere {
    pub keys: Vec<u32>,
    pub uri_ends: Vec<u32>,
}

#[frb(sync)]
pub fn song_history_here(view: SongOriginView, keys: Vec<Vec<u16>>) -> SongHistoryHere {
    fail_safe(
        || {
            let here = origins(view).history_here(&keys);
            let counted: Vec<(usize, usize)> = here
                .into_iter()
                .enumerate()
                .filter_map(|(i, end)| end.map(|end| (i, end)))
                .collect();
            SongHistoryHere {
                keys: positions(counted.iter().map(|&(i, _)| i)),
                uri_ends: positions(counted.iter().map(|&(_, end)| end)),
            }
        },
        || SongHistoryHere {
            keys: Vec::new(),
            uri_ends: Vec::new(),
        },
    )
}

fn stored(settled: Vec<SongOriginEntry>) -> Vec<(Key, Key)> {
    settled.into_iter().map(|e| (e.key, e.origin)).collect()
}

/// The bound schemes the stored record has no entry for yet, in settling
/// order: only their sessions need asking.
#[frb(sync)]
pub fn song_origins_unsettled(settled: Vec<SongOriginEntry>) -> Vec<SongScheme> {
    fail_safe(
        || {
            song_origins::unsettled(&stored(settled))
                .into_iter()
                .map(SongScheme::of)
                .collect()
        },
        Vec::new,
    )
}

/// What a bound scheme's provider said at startup.
pub struct SongOriginSession {
    pub scheme: SongScheme,
    pub signed_in: Option<Vec<u16>>,
    pub restore_failed: bool,
}

/// Whose older references are: the entries to add to the stored record
/// (none when nothing was decided) and each scheme's legacy origin.
pub struct SongSettlement {
    pub added: Vec<SongOriginEntry>,
    pub subsonic: Option<Vec<u16>>,
    pub plex: Option<Vec<u16>>,
}

/// Settles the schemes the stored record has no entry for (see
/// `song_origins::settle`). `sessions` answers for those; a scheme it
/// leaves out stays unsettled.
#[frb(sync)]
pub fn song_origins_settle(
    settled: Vec<SongOriginEntry>,
    sessions: Vec<SongOriginSession>,
) -> SongSettlement {
    fail_safe(
        || {
            let mut asked: [Option<Session>; 2] = Default::default();
            for s in sessions {
                asked[s.scheme.core().slot()] = Some(Session {
                    signed_in: s.signed_in,
                    restore_failed: s.restore_failed,
                });
            }
            let out = song_origins::settle(&stored(settled), &asked);
            let [subsonic, plex] = out.legacy;
            SongSettlement {
                added: out
                    .added
                    .into_iter()
                    .map(|(scheme, origin)| SongOriginEntry {
                        key: scheme.prefix().encode_utf16().collect(),
                        origin,
                    })
                    .collect(),
                subsonic,
                plex,
            }
        },
        || SongSettlement {
            added: Vec::new(),
            subsonic: None,
            plex: None,
        },
    )
}
