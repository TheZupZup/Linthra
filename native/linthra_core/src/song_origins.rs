//! Where the songs a stored reference names came from, for the providers
//! whose song ids only mean something on one server (`SongOrigins`,
//! lib/core/services/song_origins.dart).
//!
//! A Plex ratingKey and most Subsonic song ids are numbers their server
//! hands out: `subsonic:48211` names one song on server A and another, or
//! none, on server B. So a playlist entry or a play count of such a song
//! records the origin it was made under (the Subsonic account, the Plex
//! server), and only counts while that origin is signed in again.
//!
//! Dart keeps the sessions, the stored record and the streams, and hands in
//! what is signed in now as an [Origins]. Everything else is decided here:
//! which uris are bound, whether a reference counts, what a new one
//! records, the play-history keys, and whose the references saved before
//! origins were recorded are. Uris and origins are UTF-16 code units,
//! exactly as Dart has them (test/fixtures/song_origin_cases.txt).

use crate::playlists::Key;

/// A provider whose references are bound to an origin.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Scheme {
    Subsonic,
    Plex,
}

/// Every bound scheme, in the order older references are settled.
pub const SCHEMES: [Scheme; 2] = [Scheme::Subsonic, Scheme::Plex];

impl Scheme {
    /// The uri prefix, which is also the scheme's key in the stored record
    /// of settled origins (`song_origin_legacy_v1`).
    pub fn prefix(self) -> &'static str {
        match self {
            Scheme::Subsonic => "subsonic:",
            Scheme::Plex => "plex:",
        }
    }

    pub(crate) fn slot(self) -> usize {
        match self {
            Scheme::Subsonic => 0,
            Scheme::Plex => 1,
        }
    }
}

fn starts_with(units: &[u16], prefix: &str) -> bool {
    units.len() >= prefix.len() && prefix.bytes().zip(units).all(|(b, &u)| u16::from(b) == u)
}

fn equals(units: &[u16], text: &str) -> bool {
    units.len() == text.len() && starts_with(units, text)
}

/// The bound scheme `uri` belongs to, or none: a plain, case-sensitive
/// prefix (`Subsonic:1` and `jellyfin:1` are never bound).
pub fn scheme_of(uri: &[u16]) -> Option<Scheme> {
    SCHEMES.into_iter().find(|s| starts_with(uri, s.prefix()))
}

/// Recorded for a reference made while its provider was signed out: it
/// belongs to no origin, and so never matches one.
pub const NO_ORIGIN: &[u16] = &[];

/// What one bound scheme answers now.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct State {
    /// Its references record where they were made. Off for every scheme in
    /// builds without remote providers.
    pub binds: bool,
    /// The origin signed in now, none while signed out.
    pub current: Option<Key>,
    /// The origin older references were settled to, none while unsettled.
    pub legacy: Option<Key>,
}

/// What every bound scheme answers now.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Origins {
    pub states: [State; 2],
}

impl Origins {
    pub fn state(&self, scheme: Scheme) -> &State {
        &self.states[scheme.slot()]
    }

    /// The state `uri` is bound under, none when it isn't bound.
    fn binding(&self, uri: &[u16]) -> Option<&State> {
        scheme_of(uri)
            .map(|s| self.state(s))
            .filter(|state| state.binds)
    }

    /// Whether references to `uri` record where they were made.
    pub fn binds(&self, uri: &[u16]) -> bool {
        self.binding(uri).is_some()
    }

    /// Whether a reference to `uri` recorded with `origin` (none when it was
    /// saved before origins were recorded) names the song the library has
    /// under that uri now. Never for one from another origin or from no
    /// origin, and never while its provider is signed out.
    pub fn matches(&self, uri: &[u16], origin: Option<&[u16]>) -> bool {
        let Some(state) = self.binding(uri) else {
            return true;
        };
        let recorded = origin.or(state.legacy.as_deref());
        match recorded {
            None => false,
            Some(r) if r == NO_ORIGIN => false,
            Some(r) => state.current.as_deref() == Some(r),
        }
    }

    /// What a new reference to `uri` records: none when it isn't bound, the
    /// origin signed in now, or [NO_ORIGIN] while signed out.
    pub fn to_record(&self, uri: &[u16]) -> Option<&[u16]> {
        self.binding(uri)
            .map(|state| state.current.as_deref().unwrap_or(NO_ORIGIN))
    }

    /// The play-history key a play of `uri` finished now counts under, none
    /// when it counts for nobody (finished while its server was signed out).
    pub fn history_key_to_record(&self, uri: &[u16]) -> Option<Key> {
        match self.to_record(uri) {
            Some(origin) if origin == NO_ORIGIN => None,
            origin => Some(history_key(uri, origin)),
        }
    }

    /// For each stored play-history key, where its uri ends when its plays
    /// count now, none when they don't (see [split_history_key]).
    pub fn history_here(&self, keys: &[Key]) -> Vec<Option<usize>> {
        keys.iter()
            .map(|key| {
                let (uri, origin) = split_history_key(key);
                self.matches(uri, origin).then_some(uri.len())
            })
            .collect()
    }
}

const SEPARATOR: u16 = 0;

/// One key for a play-history entry of `uri` made under `origin`: the uri
/// itself when nothing is recorded, otherwise the uri and the origin joined
/// by a NUL. Two servers' plays of the same id then count apart.
pub fn history_key(uri: &[u16], origin: Option<&[u16]>) -> Key {
    let mut key = uri.to_vec();
    if let Some(origin) = origin {
        key.push(SEPARATOR);
        key.extend_from_slice(origin);
    }
    key
}

/// The uri and origin a [history_key] was made from: split at the first
/// NUL, so the origin keeps any later one.
pub fn split_history_key(key: &[u16]) -> (&[u16], Option<&[u16]>) {
    match key.iter().position(|&u| u == SEPARATOR) {
        None => (key, None),
        Some(at) => (&key[..at], Some(&key[at + 1..])),
    }
}

/// What a bound scheme's provider said at startup, for settling.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Session {
    /// The origin restored, none while signed out.
    pub signed_in: Option<Key>,
    /// Its saved sign-in couldn't be read (a locked or missing keyring),
    /// which says nothing about whether one was saved.
    pub restore_failed: bool,
}

/// Whose the references saved before origins were recorded are.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Settlement {
    /// Entries to add to the stored record, in settling order. Empty when
    /// nothing was decided, so nothing needs saving.
    pub added: Vec<(Scheme, Key)>,
    /// Each scheme's legacy origin from now on.
    pub legacy: [Option<Key>; 2],
}

/// The bound schemes the stored record (`settled`, key and value pairs) has
/// no entry for yet: only these need their session asked.
pub fn unsettled(settled: &[(Key, Key)]) -> Vec<Scheme> {
    SCHEMES
        .into_iter()
        .filter(|s| !settled.iter().any(|(k, _)| equals(k, s.prefix())))
        .collect()
}

/// Settles each bound scheme the stored record has no entry for: to the
/// origin restored now, or to nobody ([NO_ORIGIN]) when it is signed out.
/// One whose saved sign-in couldn't be read is left unsettled, so its older
/// references match nothing until a start that can read it, and so is one
/// `sessions` has no answer for. A settled scheme is never decided again,
/// whatever `sessions` says.
pub fn settle(settled: &[(Key, Key)], sessions: &[Option<Session>; 2]) -> Settlement {
    let mut out = Settlement::default();
    for scheme in SCHEMES {
        if let Some((_, origin)) = settled.iter().find(|(k, _)| equals(k, scheme.prefix())) {
            out.legacy[scheme.slot()] = Some(origin.clone());
            continue;
        }
        let Some(session) = &sessions[scheme.slot()] else {
            continue;
        };
        if session.signed_in.is_none() && session.restore_failed {
            continue;
        }
        let origin = session.signed_in.clone().unwrap_or_default();
        out.legacy[scheme.slot()] = Some(origin.clone());
        out.added.push((scheme, origin));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn k(s: &str) -> Key {
        s.encode_utf16().collect()
    }

    fn origins(current: Option<&str>, legacy: Option<&str>) -> Origins {
        let state = State {
            binds: true,
            current: current.map(k),
            legacy: legacy.map(k),
        };
        Origins {
            states: [state.clone(), state],
        }
    }

    #[test]
    fn schemes_are_plain_case_sensitive_prefixes() {
        assert_eq!(scheme_of(&k("subsonic:1")), Some(Scheme::Subsonic));
        assert_eq!(scheme_of(&k("plex:")), Some(Scheme::Plex));
        assert_eq!(scheme_of(&k("Subsonic:1")), None);
        assert_eq!(scheme_of(&k("jellyfin:1")), None);
        assert_eq!(scheme_of(&k("subsonic")), None);
        assert_eq!(scheme_of(&[]), None);
    }

    #[test]
    fn a_reference_counts_only_on_its_own_origin() {
        let o = origins(Some("a"), Some("a"));
        assert!(o.matches(&k("subsonic:1"), Some(&k("a"))));
        assert!(!o.matches(&k("subsonic:1"), Some(&k("b"))));
        assert!(!o.matches(&k("subsonic:1"), Some(NO_ORIGIN)));
        assert!(o.matches(&k("subsonic:1"), None));
        assert!(o.matches(&k("jellyfin:1"), Some(&k("b"))));
        let out = origins(None, Some("a"));
        assert!(!out.matches(&k("subsonic:1"), Some(&k("a"))));
        assert_eq!(out.to_record(&k("subsonic:1")), Some(NO_ORIGIN));
        assert_eq!(out.history_key_to_record(&k("subsonic:1")), None);
    }

    #[test]
    fn an_empty_signed_in_origin_still_matches_nothing() {
        let o = origins(Some(""), Some(""));
        assert!(!o.matches(&k("plex:1"), Some(&[])));
        assert!(!o.matches(&k("plex:1"), None));
        assert_eq!(o.history_key_to_record(&k("plex:1")), None);
    }

    #[test]
    fn history_keys_split_at_the_first_nul() {
        let key = history_key(&k("subsonic:1"), Some(&k("x\0y")));
        assert_eq!(key, k("subsonic:1\0x\0y"));
        assert_eq!(
            split_history_key(&key),
            (&k("subsonic:1")[..], Some(&k("x\0y")[..]))
        );
        assert_eq!(split_history_key(&k("/a.flac")), (&k("/a.flac")[..], None));
    }

    #[test]
    fn a_settled_scheme_is_never_decided_again() {
        let stored = vec![(k("subsonic:"), k("alice"))];
        let sessions = [
            Some(Session {
                signed_in: Some(k("bob")),
                restore_failed: false,
            }),
            Some(Session {
                signed_in: None,
                restore_failed: true,
            }),
        ];
        let s = settle(&stored, &sessions);
        assert!(s.added.is_empty());
        assert_eq!(s.legacy, [Some(k("alice")), None]);
        assert_eq!(unsettled(&stored), vec![Scheme::Plex]);
    }

    #[test]
    fn a_failed_restore_only_matters_while_signed_out() {
        let sessions = [
            Some(Session {
                signed_in: Some(k("alice")),
                restore_failed: true,
            }),
            Some(Session {
                signed_in: None,
                restore_failed: false,
            }),
        ];
        let s = settle(&[], &sessions);
        assert_eq!(
            s.added,
            vec![(Scheme::Subsonic, k("alice")), (Scheme::Plex, Vec::new())]
        );
        assert_eq!(s.legacy, [Some(k("alice")), Some(Vec::new())]);
    }

    #[test]
    fn a_scheme_nobody_answered_for_stays_unsettled() {
        let s = settle(&[], &[None, None]);
        assert!(s.added.is_empty());
        assert_eq!(s.legacy, [None, None]);
    }
}
