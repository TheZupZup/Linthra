//! Merging one song's copies from different servers into one library row.
//!
//! `unifyTracks` (lib/core/catalog/track_unifier.dart) calls it. Conservative
//! by design: two rows stay apart unless their title, album and artist agree
//! closely, their lengths are within two seconds, their track numbers don't
//! conflict, and they come from different servers.
//!
//! Why a score and not one exact key: two servers rarely tag a song byte for
//! byte alike. Featured artists drift (`CAREFUL` and `CAREFUL feat. Cordae`,
//! `NF` and `NF, Cordae`), album editions drift (`25` and `25 (Deluxe)`), and
//! a duration bucket splits a one-second rounding gap that straddles its edge.
//! So two eligible rows are compared on near-same length, album, title words,
//! artist words and track number, and merge only when the weighted score
//! clears a high threshold and no veto fires: keeping two rows apart beats
//! merging songs that might differ.
//!
//! Text is read with the search tokenizer ([crate::normalize]), which keeps
//! the letters of every script, so a song tagged in Cyrillic, Greek or CJK
//! merges like a Latin-tagged one.
//!
//! Inside one album that two servers both hold ([crate::album_merge]), the
//! album already says the songs belong together, so a song there merges on its
//! title alone: the same words, no conflicting disc or track number, and no
//! length gap past two seconds when both servers report one. That catches the
//! copies the score misses, a backup server that reports no length or a
//! different artist spelling, without loosening anything outside the album.

use std::collections::{HashMap, HashSet};

use crate::album_merge::{self, AlbumTrack};
use crate::normalize::normalized_tokens;

/// What the unifier needs to know about one catalog row.
#[derive(Clone, Debug, Default)]
pub struct UnifyTrack<'a> {
    pub uri: &'a str,
    /// The server it comes from; two copies from one server never merge.
    pub source: u32,
    /// Its server's place in the listener's preference, lower first.
    pub rank: u32,
    pub title: &'a str,
    pub artist: &'a str,
    pub album: &'a str,
    pub duration_secs: i64,
    pub track_number: Option<i64>,
    /// The server's album id (`jellyfin:al-1`), empty when it reported none.
    pub album_id: &'a str,
    pub album_artist: &'a str,
    pub disc_number: Option<i64>,
}

impl UnifyTrack<'_> {
    fn album_track(&self) -> AlbumTrack<'_> {
        AlbumTrack {
            source: self.source,
            rank: self.rank,
            album_id: self.album_id,
            album: self.album,
            artist: self.artist,
            album_artist: self.album_artist,
        }
    }
}

/// The library the catalog makes.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Unified {
    /// Each row a list of indices into the tracks: one track that merges
    /// with nothing, or every copy of a song found on two or more servers,
    /// best-preferred first. In the order of each row's first track.
    pub rows: Vec<Vec<u32>>,
    /// For each track, the track whose album id it shows when its album is
    /// held by more than one server ([album_merge::Catalog]); None to keep its
    /// own.
    pub album_from: Vec<Option<u32>>,
}

/// Copies whose lengths differ by more than this are different songs (a radio
/// edit and an extended mix); a re-encode can move a length by a second.
const NEAR_DURATION_SECS: u64 = 2;
const W_TITLE: f64 = 0.45;
const W_ALBUM: f64 = 0.30;
const W_ARTIST: f64 = 0.25;
/// The score two copies must reach to merge: high, so a single strong field
/// disagreeing keeps them apart.
pub const MATCH_SCORE: f64 = 0.9;

const FEAT_WORDS: [&str; 3] = ["feat", "ft", "featuring"];
const ARTIST_STOPWORDS: [&str; 4] = ["feat", "ft", "featuring", "and"];

/// One row's tokens, worked out once.
struct Identity {
    title: Vec<String>,
    album: HashSet<String>,
    artist: HashSet<String>,
    block: Option<String>,
}

impl Identity {
    fn of(track: &UnifyTrack) -> Self {
        let artist_tokens = normalized_tokens(track.artist);
        // An edition (`(Deluxe)`, `- 2019 Remaster`) says nothing about which
        // song this is.
        let album_tokens = normalized_tokens(album_merge::edition_free(track.album));
        let title = core_title_tokens(track.title);
        let block = (track.duration_secs > 0
            && !artist_tokens.is_empty()
            && !album_tokens.is_empty()
            && !title.is_empty())
        .then(|| {
            // `The Beatles` and `Beatles` block together.
            let lead = match artist_tokens.as_slice() {
                [the, next, ..] if the == "the" => next,
                [first, ..] => first,
                [] => unreachable!("checked above"),
            };
            format!("{lead}|{}", title[0])
        });
        Identity {
            artist: artist_tokens
                .into_iter()
                .filter(|t| !ARTIST_STOPWORDS.contains(&t.as_str()))
                .collect(),
            album: album_tokens.into_iter().collect(),
            title,
            block,
        }
    }
}

/// `\w` in a Dart regular expression: ASCII letters, digits and `_`.
fn is_word(c: Option<char>) -> bool {
    c.is_some_and(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// Where a whole word `feat`, `ft` or `featuring` starts in `chars` at or
/// after `from`, and its length: `\b(?:feat|ft|featuring)\b`.
fn feat_word_at(chars: &[char], at: usize) -> Option<usize> {
    if is_word(at.checked_sub(1).and_then(|i| chars.get(i).copied())) {
        return None;
    }
    // The alternation tries `feat` before `featuring`, then backtracks when
    // no boundary follows, as the regex does.
    FEAT_WORDS.iter().find_map(|word| {
        let len = word.chars().count();
        let matches = word.chars().enumerate().all(|(k, w)| {
            chars
                .get(at + k)
                .is_some_and(|c| c.eq_ignore_ascii_case(&w))
        });
        (matches && !is_word(chars.get(at + len).copied())).then_some(len)
    })
}

/// The title with featured-artist qualifiers taken out, matched without
/// regard to ASCII case:
/// `[\(\[][^\)\]]*\b(?:feat|ft|featuring)\b[^\)\]]*[\)\]]` anywhere, then
/// `\b(?:feat|ft|featuring)\b[^\(\[]*$` at the end, each replaced with a
/// space. So `Careful (feat. Cordae)` and `CAREFUL feat. Cordae` both read as
/// `careful`, while `Hello (Live)` keeps its version marker. Case is left to
/// the tokenizer: lower-casing here would apply Rust's final-sigma rule,
/// which Dart's `toLowerCase` doesn't.
fn strip_featured(title: &str) -> String {
    let chars: Vec<char> = title.chars().collect();
    let mut kept = String::with_capacity(chars.len());
    let mut i = 0;
    while i < chars.len() {
        if matches!(chars[i], '(' | '[') {
            if let Some(close) = chars[i + 1..].iter().position(|c| matches!(c, ')' | ']')) {
                let end = i + 1 + close;
                if (i + 1..end).any(|k| feat_word_at(&chars, k).is_some_and(|len| k + len <= end)) {
                    kept.push(' ');
                    i = end + 1;
                    continue;
                }
            }
        }
        kept.push(chars[i]);
        i += 1;
    }
    let chars: Vec<char> = kept.chars().collect();
    for at in 0..chars.len() {
        if let Some(len) = feat_word_at(&chars, at) {
            if !chars[at + len..].iter().any(|c| matches!(c, '(' | '[')) {
                let mut out: String = chars[..at].iter().collect();
                out.push(' ');
                return out;
            }
        }
    }
    kept
}

fn core_title_tokens(title: &str) -> Vec<String> {
    normalized_tokens(&strip_featured(title))
}

fn jaccard(a: &HashSet<&String>, b: &HashSet<&String>) -> f64 {
    if a.is_empty() && b.is_empty() {
        return 1.0;
    }
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    let intersection = a.iter().filter(|t| b.contains(*t)).count();
    let union = a.len() + b.len() - intersection;
    if union == 0 {
        0.0
    } else {
        intersection as f64 / union as f64
    }
}

fn containment(a: &HashSet<String>, b: &HashSet<String>) -> f64 {
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    let intersection = a.iter().filter(|t| b.contains(*t)).count();
    intersection as f64 / a.len().min(b.len()) as f64
}

/// How confidently two eligible rows are the same song, in [0, 1]; 0 for a
/// veto (lengths more than two seconds apart, or conflicting track or disc
/// numbers).
fn score(a: &UnifyTrack, ia: &Identity, b: &UnifyTrack, ib: &Identity) -> f64 {
    if a.duration_secs.abs_diff(b.duration_secs) > NEAR_DURATION_SECS {
        return 0.0;
    }
    if !agree(a.track_number, b.track_number) || !agree(a.disc_number, b.disc_number) {
        return 0.0;
    }
    let title = if ia.title == ib.title {
        1.0
    } else {
        jaccard(&ia.title.iter().collect(), &ib.title.iter().collect())
    };
    W_TITLE * title
        + W_ALBUM * containment(&ia.album, &ib.album)
        + W_ARTIST * containment(&ia.artist, &ib.artist)
}

/// `isLikelySameTrack`: both rows carry enough to match (the same test that
/// puts a row in a block) and their score clears [MATCH_SCORE].
pub fn is_likely_same(a: &UnifyTrack, b: &UnifyTrack) -> bool {
    let (ia, ib) = (Identity::of(a), Identity::of(b));
    ia.block.is_some() && ib.block.is_some() && score(a, &ia, b, &ib) >= MATCH_SCORE
}

/// `isCurrentPlaybackTrack` (lib/core/catalog/now_playing_match.dart): the
/// same copy by uri, or the same song from another server. Two rows from one
/// server only ever match by uri.
pub fn is_current_playback(row: &UnifyTrack, current: &UnifyTrack) -> bool {
    if row.uri == current.uri {
        return true;
    }
    row.source != current.source && is_likely_same(row, current)
}

/// Dart orders strings by UTF-16 code units.
fn utf16_cmp(a: &str, b: &str) -> std::cmp::Ordering {
    a.encode_utf16().cmp(b.encode_utf16())
}

/// The library `tracks` make: its rows, and which albums two servers share.
pub fn unify(tracks: &[UnifyTrack]) -> Unified {
    let identities: Vec<Identity> = tracks.iter().map(Identity::of).collect();
    let album_tracks: Vec<AlbumTrack> = tracks.iter().map(UnifyTrack::album_track).collect();
    let mut albums = album_merge::Catalog::new(&album_tracks);
    albums.merge_titles();
    let merged_album = album_merge::merged_album_of(&album_tracks, &albums.adopted());

    let by_preference = |&a: &usize, &b: &usize| {
        tracks[a]
            .rank
            .cmp(&tracks[b].rank)
            .then_with(|| utf16_cmp(tracks[a].uri, tracks[b].uri))
    };

    // Each block's rows join groups the same way: each joins the first group
    // whose anchor (its most preferred copy) it matches and whose server it
    // doesn't already have, else starts its own.
    let place = |groups: &mut Vec<Vec<usize>>,
                 members: &mut Vec<usize>,
                 matches: &dyn Fn(usize, usize) -> bool| {
        members.sort_by(by_preference);
        let first_group = groups.len();
        for &i in members.iter() {
            let target = (first_group..groups.len()).find(|&g| {
                let group = &groups[g];
                !group.iter().any(|&m| tracks[m].source == tracks[i].source) && matches(group[0], i)
            });
            match target {
                Some(g) => groups[g].push(i),
                None => groups.push(vec![i]),
            }
        }
    };
    let mut groups: Vec<Vec<usize>> = Vec::new();

    // First, songs inside an album two servers share, by title.
    let mut album_blocks: HashMap<(u32, &[String]), Vec<usize>> = HashMap::new();
    let mut album_block_order: Vec<(u32, &[String])> = Vec::new();
    for (i, album) in merged_album.iter().enumerate() {
        let (Some(album), false) = (album, identities[i].title.is_empty()) else {
            continue;
        };
        let key = (*album, identities[i].title.as_slice());
        album_blocks
            .entry(key)
            .or_insert_with(|| {
                album_block_order.push(key);
                Vec::new()
            })
            .push(i);
    }
    for key in album_block_order {
        let mut members = album_blocks.remove(&key).unwrap_or_default();
        // A title one server uses twice on the album (two `Intro`s) only
        // merges on agreeing track numbers.
        let mut per_source: HashMap<u32, usize> = HashMap::new();
        for &m in &members {
            *per_source.entry(tracks[m].source).or_default() += 1;
        }
        let repeated = per_source.values().any(|&n| n > 1);
        let matches =
            |anchor: usize, i: usize| same_album_song(&tracks[anchor], &tracks[i], repeated);
        place(&mut groups, &mut members, &matches);
    }
    // Every group so far came from the album pass: its merged rows sit out
    // the second.
    let merged: HashSet<usize> = groups
        .iter()
        .filter(|g| g.len() > 1)
        .flatten()
        .copied()
        .collect();

    // Then every other row, by score. Block: only rows that share an
    // artist's first word and a title's first word are ever compared.
    let mut blocks: HashMap<&str, Vec<usize>> = HashMap::new();
    let mut block_order: Vec<&str> = Vec::new();
    for (i, identity) in identities.iter().enumerate() {
        if merged.contains(&i) {
            continue;
        }
        if let Some(key) = identity.block.as_deref() {
            blocks
                .entry(key)
                .or_insert_with(|| {
                    block_order.push(key);
                    Vec::new()
                })
                .push(i);
        }
    }
    for key in block_order {
        let mut members = blocks.remove(key).unwrap_or_default();
        let matches = |anchor: usize, i: usize| {
            score(
                &tracks[anchor],
                &identities[anchor],
                &tracks[i],
                &identities[i],
            ) >= MATCH_SCORE
        };
        place(&mut groups, &mut members, &matches);
    }

    let mut group_of_uri: HashMap<&str, usize> = HashMap::new();
    for (g, group) in groups.iter().enumerate() {
        for &m in group {
            group_of_uri.insert(tracks[m].uri, g);
        }
    }

    let mut emitted: HashSet<usize> = HashSet::new();
    let mut rows = Vec::new();
    for (i, track) in tracks.iter().enumerate() {
        let group = group_of_uri.get(track.uri).map(|&g| (g, &groups[g]));
        let merges = group.is_some_and(|(_, members)| {
            members
                .iter()
                .map(|&m| tracks[m].source)
                .collect::<HashSet<_>>()
                .len()
                >= 2
        });
        match group {
            Some((g, members)) if merges => {
                if emitted.insert(g) {
                    let mut ordered = members.clone();
                    ordered.sort_by(by_preference);
                    rows.push(ordered.into_iter().map(|m| m as u32).collect());
                }
            }
            _ => rows.push(vec![i as u32]),
        }
    }
    // Editions merge last: they need the songs matched across them.
    albums.merge_editions(&rows);
    Unified {
        rows,
        album_from: albums.adopted(),
    }
}

/// Whether two copies of one title, from two servers, on an album both hold
/// are the same song: no disc or track number that disagrees (and agreeing
/// track numbers when `repeated`, a server using the title twice), and
/// lengths within [NEAR_DURATION_SECS] when both servers report one.
fn same_album_song(a: &UnifyTrack, b: &UnifyTrack, repeated: bool) -> bool {
    if repeated && (a.track_number.is_none() || b.track_number.is_none()) {
        return false;
    }
    if !agree(a.track_number, b.track_number) || !agree(a.disc_number, b.disc_number) {
        return false;
    }
    a.duration_secs <= 0
        || b.duration_secs <= 0
        || a.duration_secs.abs_diff(b.duration_secs) <= NEAR_DURATION_SECS
}

/// Two numbers that don't conflict: equal, or one of them unknown.
fn agree(x: Option<i64>, y: Option<i64>) -> bool {
    match (x, y) {
        (Some(x), Some(y)) => x == y,
        _ => true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track<'a>(
        uri: &'a str,
        source: u32,
        title: &'a str,
        artist: &'a str,
        album: &'a str,
    ) -> UnifyTrack<'a> {
        UnifyTrack {
            uri,
            source,
            rank: source,
            title,
            artist,
            album,
            duration_secs: 200,
            track_number: None,
            ..UnifyTrack::default()
        }
    }

    #[test]
    fn strips_featured_artists_but_keeps_versions() {
        assert_eq!(core_title_tokens("Careful (feat. Cordae)"), ["careful"]);
        assert_eq!(core_title_tokens("CAREFUL feat. Cordae"), ["careful"]);
        assert_eq!(core_title_tokens("Song [ft. X] (Live)"), ["song", "live"]);
        assert_eq!(core_title_tokens("Hello (Live)"), ["hello", "live"]);
        // A word that only starts with "feat" is not one.
        assert_eq!(core_title_tokens("Feather"), ["feather"]);
        // A trailing feat before a bracket keeps the bracket.
        assert_eq!(
            core_title_tokens("A feat. B (Remix)"),
            ["a", "feat", "b", "remix"]
        );
    }

    #[test]
    fn merges_copies_from_two_servers_only() {
        let tracks = [
            track("jellyfin:1", 0, "Careful", "NF", "Hope"),
            track(
                "subsonic:9",
                1,
                "Careful (feat. Cordae)",
                "NF, Cordae",
                "Hope (Deluxe)",
            ),
            track("jellyfin:2", 0, "Careful", "NF", "Hope"),
        ];
        // The two Jellyfin rows never merge with each other; the Subsonic one
        // joins the first.
        assert_eq!(unify(&tracks).rows, vec![vec![0, 1], vec![2]]);
    }

    #[test]
    fn issue_877_non_latin_songs_merge_too() {
        let tracks = [
            track("jellyfin:1", 0, "Группа крови", "Кино", "Группа крови"),
            track("subsonic:1", 1, "Группа крови", "Кино", "Группа крови"),
            track("jellyfin:2", 0, "夜に駆ける", "YOASOBI", "THE BOOK"),
            track("subsonic:2", 1, "夜に駆ける", "YOASOBI", "THE BOOK"),
        ];
        assert_eq!(unify(&tracks).rows, vec![vec![0, 1], vec![2, 3]]);
    }

    #[test]
    fn vetoes_keep_different_songs_apart() {
        let mut a = track("jellyfin:1", 0, "Song", "Artist", "Album");
        let mut b = track("subsonic:1", 1, "Song", "Artist", "Album");
        b.duration_secs = 260;
        assert_eq!(unify(&[a.clone(), b.clone()]).rows, vec![vec![0], vec![1]]);
        b.duration_secs = 201;
        a.track_number = Some(1);
        b.track_number = Some(2);
        assert_eq!(unify(&[a, b]).rows, vec![vec![0], vec![1]]);
    }

    #[test]
    fn two_servers_tag_one_song_a_little_differently() {
        let hello = track("jellyfin:1", 0, "Hello", "Adele", "25");
        let careful = track("jellyfin:1", 0, "CAREFUL", "NF", "The Search");
        let cafe = track("jellyfin:1", 0, "Café", "Beyoncé", "25");
        let other = |title, artist, album| track("subsonic:1", 1, title, artist, album);
        for (a, b) in [
            (&hello, other("Hello", "Adele", "25")),
            (&hello, other("Hello", "Adele", "25 (Deluxe)")),
            (&cafe, other("cafe", "beyonce", "25")),
            (&careful, other("CAREFUL feat. Cordae", "NF", "The Search")),
            (
                &careful,
                other("CAREFUL (feat. Cordae)", "NF", "The Search"),
            ),
            (&careful, other("CAREFUL", "NF, Cordae", "The Search")),
            (
                &careful,
                other("CAREFUL feat. Cordae", "NF, Cordae", "The Search"),
            ),
        ] {
            assert!(is_likely_same(a, &b), "{a:?} and {b:?}");
            assert!(is_likely_same(&b, a), "{b:?} and {a:?}");
        }
    }

    #[test]
    fn anything_that_really_differs_keeps_two_songs_apart() {
        let hello = track("jellyfin:1", 0, "Hello", "Adele", "25");
        let other = |title, artist, album| track("subsonic:1", 1, title, artist, album);
        for b in [
            other("Hello", "Adele", "21"),
            other("Hello", "Lionel", "25"),
            other("Hello (Live)", "Adele", "25"),
            other("Hello", "", "25"),
            other("Hello", "Adele", ""),
        ] {
            assert!(!is_likely_same(&hello, &b), "{b:?}");
        }
        let lasting = |duration_secs| UnifyTrack {
            duration_secs,
            ..other("Hello", "Adele", "25")
        };
        for near in 198..=202 {
            assert!(is_likely_same(&hello, &lasting(near)), "{near} s");
        }
        for far in [0, 197, 203, 400] {
            assert!(!is_likely_same(&hello, &lasting(far)), "{far} s");
        }
        // Numbers only speak when both sides have one.
        let numbered = |uri, source, number| UnifyTrack {
            track_number: number,
            ..track(uri, source, "Hello", "Adele", "25")
        };
        let third = numbered("jellyfin:1", 0, Some(3));
        assert!(is_likely_same(&third, &numbered("subsonic:1", 1, Some(3))));
        assert!(is_likely_same(&third, &numbered("subsonic:1", 1, None)));
        assert!(!is_likely_same(&third, &numbered("subsonic:1", 1, Some(4))));
    }

    #[test]
    fn a_servers_own_id_never_makes_two_songs_one() {
        // Both servers have a song 101.
        let apart = [
            track("jellyfin:101", 0, "Alpha", "A", "One"),
            track("subsonic:101", 1, "Beta", "A", "Two"),
        ];
        assert_eq!(unify(&apart).rows, vec![vec![0], vec![1]]);
        let same = [
            track("jellyfin:101", 0, "Alpha", "A", "One"),
            track("subsonic:101", 1, "Alpha", "A", "One"),
        ];
        assert_eq!(unify(&same).rows, vec![vec![0, 1]]);
    }

    #[test]
    fn the_preferred_servers_copy_comes_first() {
        let mut tracks = [
            track("jellyfin:1", 0, "Hello", "Adele", "25"),
            track("subsonic:1", 1, "Hello", "Adele", "25"),
        ];
        assert_eq!(unify(&tracks).rows, vec![vec![0, 1]]);
        (tracks[0].rank, tracks[1].rank) = (1, 0);
        assert_eq!(unify(&tracks).rows, vec![vec![1, 0]]);
        // A song only the other server has is still there.
        assert_eq!(unify(&tracks[..1]).rows, vec![vec![0]]);
    }

    #[test]
    fn one_title_on_two_different_albums_stays_two_songs() {
        let tracks = [
            track("jellyfin:1", 0, "Intro", "Adele", "Album A"),
            track("subsonic:1", 1, "Intro", "Adele", "Album B"),
        ];
        assert_eq!(unify(&tracks).rows, vec![vec![0], vec![1]]);
    }

    #[test]
    fn untagged_files_never_merge_on_their_name() {
        let tracks = [
            track("/m/song.mp3", 0, "song.mp3", "", ""),
            track("jellyfin:1", 1, "song.mp3", "", ""),
        ];
        assert_eq!(unify(&tracks).rows, vec![vec![0], vec![1]]);
    }

    #[test]
    fn a_merged_song_keeps_the_place_of_its_first_copy() {
        let tracks = [
            track("jellyfin:1", 0, "Hello", "Adele", "25"),
            track("/m/b.mp3", 2, "b.mp3", "", ""),
            track("subsonic:1", 1, "Hello", "Adele", "25"),
        ];
        assert_eq!(unify(&tracks).rows, vec![vec![0, 2], vec![1]]);
    }
}

#[cfg(test)]
mod current_playback_tests {
    use super::*;

    fn track<'a>(uri: &'a str, source: u32, title: &'a str, number: Option<i64>) -> UnifyTrack<'a> {
        UnifyTrack {
            uri,
            source,
            rank: 0,
            title,
            artist: "NF",
            album: "The Search",
            duration_secs: 180,
            track_number: number,
            ..UnifyTrack::default()
        }
    }

    #[test]
    fn matches_the_same_copy_and_the_same_song_elsewhere() {
        let playing = track("jellyfin:1", 0, "CAREFUL", Some(1));
        assert!(is_current_playback(
            &track("jellyfin:1", 0, "x", None),
            &playing
        ));
        assert!(is_current_playback(
            &track("subsonic:9", 1, "CAREFUL (feat. Cordae)", Some(1)),
            &playing
        ));
    }

    #[test]
    fn never_matches_another_row_of_the_same_server_by_tags() {
        let playing = track("jellyfin:1", 0, "CAREFUL", Some(1));
        assert!(!is_current_playback(
            &track("jellyfin:2", 0, "CAREFUL", Some(1)),
            &playing
        ));
        assert!(!is_current_playback(
            &track("subsonic:9", 1, "CAREFUL", Some(2)),
            &playing
        ));
    }

    #[test]
    fn an_untagged_row_only_matches_its_own_uri() {
        let mut untagged = track("/music/a.flac", 1, "a", None);
        untagged.duration_secs = 0;
        let mut playing = track("/music/b.flac", 0, "a", None);
        playing.duration_secs = 0;
        assert!(!is_current_playback(&untagged, &playing));
    }
}
