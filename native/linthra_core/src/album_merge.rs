//! One album held by two servers, shown as one album.
//!
//! A listener with a main server and a backup sees each album twice: every
//! server names its albums with its own ids (`jellyfin:…`, `subsonic:…`), and
//! the Library groups albums by that id. Songs the two servers share already
//! collapse into one row ([crate::track_unifier]) that shows the preferred
//! copy, but a song only one server has keeps that server's album id and
//! opens a second album with the same title.
//!
//! So albums from different servers are merged here when they are plainly the
//! same album, in two passes that both lean towards leaving albums apart.
//!
//! The title pass ([Catalog::merge_titles]) runs before songs are matched:
//!
//! - Two albums of one server never merge, whatever they are called.
//! - The title must match word for word (after case and accents fold).
//! - The artist must be known and the same words on both sides: an album
//!   artist on one server can stand against the artist every track shares
//!   on the other; `feat.` guests, `and` and a leading `The` drop out. An
//!   album whose tracks share no artist (a compilation with no album artist)
//!   never merges.
//! - When a server has two albums that could join the same album on the other
//!   (two `Greatest Hits` by one artist, say), none of them merge.
//!
//! The edition pass ([Catalog::merge_editions]) runs once songs are matched.
//! `25` on one server and `25 (Deluxe Edition)` on the other merge only when
//! the titles agree once edition words in a trailing bracket or after a
//! dash are set aside, the artist matches as above, and at least one song
//! was matched across the two. A deluxe edition nobody shares a song with
//! stays its own album.
//!
//! A merged album takes the album id of its most preferred server that has
//! one, so the Library's album ids, routes and Android Auto ids keep working
//! unchanged. The rows themselves are never touched: every copy keeps its own
//! uri and plays from its own server.
//!
//! Nothing here depends on the order tracks arrive in: an album's title and
//! artist are worked out from all its tracks, and every choice is broken by
//! preference, then by id.

use std::collections::{BTreeSet, HashMap, HashSet};

use crate::normalize::normalized_tokens;

/// What album merging reads of one catalog row.
#[derive(Clone, Copy, Debug, Default)]
pub struct AlbumTrack<'a> {
    /// The server it comes from.
    pub source: u32,
    /// Its server's place in the listener's preference, lower first.
    pub rank: u32,
    /// The server's album id, namespaced by the source (`jellyfin:al-1`);
    /// empty when the server reported none.
    pub album_id: &'a str,
    pub album: &'a str,
    pub artist: &'a str,
    pub album_artist: &'a str,
}

/// Words that tie artists together rather than name one.
const ARTIST_STOPWORDS: [&str; 4] = ["feat", "ft", "featuring", "and"];

/// Words that mark an edition of an album rather than another album, read in
/// a trailing bracket or after a trailing dash. `Version` is left out on
/// purpose: `(Taylor's Version)` is a re-recording, not an edition.
const EDITION_WORDS: [&str; 9] = [
    "deluxe",
    "edition",
    "remaster",
    "remastered",
    "expanded",
    "anniversary",
    "bonus",
    "reissue",
    "explicit",
];

/// For each track, the index of a track whose album id it should show, or
/// `None` to keep its own: the title pass alone. See [Catalog].
#[cfg(test)]
fn merge(tracks: &[AlbumTrack]) -> Vec<Option<u32>> {
    let mut catalog = Catalog::new(tracks);
    catalog.merge_titles();
    catalog.adopted()
}

/// For each track, which merged album it belongs to (numbered from 0), or
/// `None` when its album was not merged. Two tracks share a number exactly
/// when they show the same album id.
pub fn merged_album_of(tracks: &[AlbumTrack], adopted: &[Option<u32>]) -> Vec<Option<u32>> {
    let mut numbers: HashMap<&str, u32> = HashMap::new();
    adopted
        .iter()
        .map(|a| {
            a.map(|t| {
                let next = numbers.len() as u32;
                *numbers
                    .entry(tracks[t as usize].album_id.trim())
                    .or_insert(next)
            })
        })
        .collect()
}

/// `title` without the edition it names: trailing brackets and dashed
/// suffixes that hold an edition word are cut, as often as they repeat.
/// `Abbey Road (2019 Remaster) [Deluxe]` is `Abbey Road`; `Hello (Live)` and
/// `Fearless (Taylor's Version)` keep their brackets.
pub fn edition_free(title: &str) -> &str {
    let mut rest = title.trim_end();
    loop {
        let cut = trailing_bracket(rest).or_else(|| trailing_dash(rest));
        match cut {
            // A title that is nothing but an edition (`(Deluxe)`) keeps it.
            Some((kept, part)) if names_edition(part) && !kept.trim().is_empty() => {
                rest = kept.trim_end()
            }
            _ => return rest,
        }
    }
}

/// `text` split before its trailing `( … )` or `[ … ]`, and that bracket's
/// inside.
fn trailing_bracket(text: &str) -> Option<(&str, &str)> {
    let open = match text.chars().last()? {
        ')' => '(',
        ']' => '[',
        _ => return None,
    };
    let start = text.rfind(open)?;
    Some((&text[..start], &text[start + 1..text.len() - 1]))
}

/// `text` split before its last ` - `, and what follows it.
fn trailing_dash(text: &str) -> Option<(&str, &str)> {
    let at = text.rfind(" - ")?;
    Some((&text[..at], &text[at + 3..]))
}

fn names_edition(part: &str) -> bool {
    normalized_tokens(part)
        .iter()
        .any(|w| EDITION_WORDS.contains(&w.as_str()))
}

/// One album as one server holds it.
struct ServerAlbum {
    source: u32,
    /// Its title's number in [Words]: the title most of its tracks carry
    /// (the smallest on a tie), so one badly tagged track can't rename it and
    /// the order tracks come in doesn't matter.
    title: u32,
    /// The title's number with its edition set aside.
    edition_free: u32,
    /// The server's album id, empty when it gave none.
    id: String,
    /// The best rank among its tracks.
    rank: u32,
    /// The artist words that name it; empty when they don't (see [label]).
    /// Only worked out for albums that could merge.
    label: Option<BTreeSet<String>>,
    tracks: Vec<usize>,
}

/// Each distinct text's words, worked out once and numbered: a catalog
/// repeats every album and artist name on many tracks. Two texts with the
/// same words (`Daft Punk` and `daft  punk`) get the same number; 0 is no
/// words at all.
struct Words<'a> {
    by_text: HashMap<&'a str, u32>,
    by_words: HashMap<String, u32>,
    joined: Vec<String>,
}

impl<'a> Words<'a> {
    fn new() -> Self {
        Words {
            by_text: HashMap::new(),
            by_words: HashMap::from([(String::new(), 0)]),
            joined: vec![String::new()],
        }
    }

    fn of(&mut self, text: &'a str) -> u32 {
        if let Some(&n) = self.by_text.get(text) {
            return n;
        }
        let joined = normalized_tokens(text).join(" ");
        let n = self.number(joined);
        self.by_text.insert(text, n);
        n
    }

    fn number(&mut self, joined: String) -> u32 {
        let next = self.joined.len() as u32;
        *self.by_words.entry(joined).or_insert_with_key(|words| {
            self.joined.push(words.clone());
            next
        })
    }

    fn text(&self, n: u32) -> &str {
        &self.joined[n as usize]
    }

    /// The words that name an artist, without the ones that join artists or
    /// a leading `The` (`The Weeknd` and `Weeknd`).
    fn artist(&mut self, text: &'a str) -> BTreeSet<String> {
        let n = self.of(text);
        let words: Vec<&str> = self
            .text(n)
            .split(' ')
            .filter(|w| !w.is_empty() && !ARTIST_STOPWORDS.contains(w))
            .collect();
        let skip = usize::from(words.len() > 1 && words[0] == "the");
        words[skip..].iter().map(|w| (*w).to_owned()).collect()
    }
}

/// The catalog as album merging sees it: every server's albums, and the
/// albums merged so far.
pub struct Catalog<'a, 't> {
    tracks: &'t [AlbumTrack<'a>],
    words: Words<'a>,
    albums: Vec<ServerAlbum>,
    /// For each track, its album in [Catalog::albums].
    album_of: Vec<Option<usize>>,
    /// For each album, the merged album it belongs to: an index into
    /// [Catalog::groups], or None while it stands alone.
    group_of: Vec<Option<usize>>,
    groups: Vec<Vec<usize>>,
    /// Whether any merge is possible at all: some album id, two servers.
    active: bool,
}

impl<'a, 't> Catalog<'a, 't> {
    pub fn new(tracks: &'t [AlbumTrack<'a>]) -> Self {
        let first_source = tracks.first().map(|t| t.source);
        let active = tracks.iter().any(|t| !t.album_id.trim().is_empty())
            && tracks.iter().any(|t| Some(t.source) != first_source);
        let mut catalog = Catalog {
            tracks,
            words: Words::new(),
            albums: Vec::new(),
            album_of: vec![None; tracks.len()],
            group_of: Vec::new(),
            groups: Vec::new(),
            active,
        };
        if active {
            catalog.collect_albums();
        }
        catalog
    }

    /// Every album of every server. Tracks with no album title belong to
    /// none.
    fn collect_albums(&mut self) {
        #[derive(Hash, PartialEq, Eq)]
        enum Key<'a> {
            /// The server's own album id.
            Id(u32, &'a str),
            /// No id: the title and the track's own artist words, the way
            /// the Library groups such tracks.
            Name(u32, u32, u32),
        }

        let tracks = self.tracks;
        let words = &mut self.words;
        let mut slots: HashMap<Key, usize> = HashMap::new();
        for (i, track) in tracks.iter().enumerate() {
            let title = words.of(track.album);
            if title == 0 {
                continue;
            }
            let id = track.album_id.trim();
            let key = if id.is_empty() {
                let album_artist = words.of(track.album_artist);
                let artist = if album_artist == 0 {
                    words.of(track.artist)
                } else {
                    album_artist
                };
                Key::Name(track.source, title, artist)
            } else {
                Key::Id(track.source, id)
            };
            let albums = &mut self.albums;
            let slot = *slots.entry(key).or_insert_with(|| {
                albums.push(ServerAlbum {
                    source: track.source,
                    title,
                    edition_free: 0,
                    id: id.to_owned(),
                    rank: track.rank,
                    label: None,
                    tracks: Vec::new(),
                });
                albums.len() - 1
            });
            let album = &mut self.albums[slot];
            album.rank = album.rank.min(track.rank);
            album.tracks.push(i);
            self.album_of[i] = Some(slot);
        }
        for album in &mut self.albums {
            let titles: Vec<u32> = album
                .tracks
                .iter()
                .map(|&t| words.of(tracks[t].album))
                .collect();
            album.title = majority(titles.into_iter(), words);
        }
        self.group_of = vec![None; self.albums.len()];
    }

    /// The album's artist words, worked out on first use.
    fn label(&mut self, album: usize) -> &BTreeSet<String> {
        if self.albums[album].label.is_none() {
            let label = label(self.tracks, &self.albums[album].tracks, &mut self.words);
            self.albums[album].label = Some(label);
        }
        self.albums[album].label.as_ref().expect("set above")
    }

    /// The title pass: albums of one title from different servers.
    pub fn merge_titles(&mut self) {
        if !self.active {
            return;
        }
        let mut by_title: HashMap<u32, Vec<usize>> = HashMap::new();
        for (a, album) in self.albums.iter().enumerate() {
            by_title.entry(album.title).or_default().push(a);
        }
        let candidates: Vec<Vec<usize>> = by_title
            .into_values()
            .filter(|members| self.worth_comparing(members))
            .collect();
        for members in candidates {
            for &a in &members {
                self.label(a);
            }
            let linked = |albums: &[ServerAlbum], x: usize, y: usize| {
                let (a, b) = (&albums[x], &albums[y]);
                a.source != b.source && same_artist(a, b)
            };
            for group in components(&self.albums, &members, linked) {
                self.join(group);
            }
        }
    }

    /// The edition pass: albums whose titles agree once their editions are
    /// set aside, from different servers, that share a matched song. `rows`
    /// are the library rows the songs make, as indices into the tracks.
    pub fn merge_editions(&mut self, rows: &[Vec<u32>]) {
        if !self.active {
            return;
        }
        // The album units so far: a merged album, or an album alone.
        let unit_of = |catalog: &Self, album: usize| match catalog.group_of[album] {
            Some(g) => catalog.groups[g][0],
            None => album,
        };

        // Which units a matched song links.
        let mut shared: HashSet<(usize, usize)> = HashSet::new();
        for row in rows.iter().filter(|r| r.len() > 1) {
            let units: BTreeSet<usize> = row
                .iter()
                .filter_map(|&t| self.album_of[t as usize])
                .map(|a| unit_of(self, a))
                .collect();
            let units: Vec<usize> = units.into_iter().collect();
            for (k, &x) in units.iter().enumerate() {
                for &y in &units[k + 1..] {
                    shared.insert((x, y));
                    shared.insert((y, x));
                }
            }
        }
        if shared.is_empty() {
            return;
        }

        let linked_units: BTreeSet<usize> = shared.iter().map(|&(x, _)| x).collect();
        let mut by_title: HashMap<u32, Vec<usize>> = HashMap::new();
        for &unit in &linked_units {
            let free = self.edition_free_title(unit);
            by_title.entry(free).or_default().push(unit);
        }
        for members in by_title.into_values().filter(|m| m.len() > 1) {
            for &unit in &members {
                self.label(unit);
            }
            let sources: Vec<HashSet<u32>> = members
                .iter()
                .map(|&u| {
                    self.unit_members(u)
                        .iter()
                        .map(|&a| self.albums[a].source)
                        .collect()
                })
                .collect();
            let index: HashMap<usize, usize> =
                members.iter().enumerate().map(|(k, &u)| (u, k)).collect();
            let linked = |albums: &[ServerAlbum], x: usize, y: usize| {
                albums[x].title != albums[y].title
                    && shared.contains(&(x, y))
                    && sources[index[&x]].is_disjoint(&sources[index[&y]])
                    && same_artist(&albums[x], &albums[y])
            };
            for group in components(&self.albums, &members, linked) {
                // Each server once across the whole merged album.
                let mut seen: HashSet<u32> = HashSet::new();
                let all: Vec<usize> = group.iter().flat_map(|&u| self.unit_members(u)).collect();
                if all.iter().all(|&a| seen.insert(self.albums[a].source)) {
                    self.join(all);
                }
            }
        }
    }

    /// The albums of the unit `unit` leads.
    fn unit_members(&self, unit: usize) -> Vec<usize> {
        match self.group_of[unit] {
            Some(g) => self.groups[g].clone(),
            None => vec![unit],
        }
    }

    /// The number of `album`'s title with its edition set aside.
    fn edition_free_title(&mut self, album: usize) -> u32 {
        if self.albums[album].edition_free == 0 {
            let tracks = self.tracks;
            let words = &mut self.words;
            let free: Vec<u32> = self.albums[album]
                .tracks
                .iter()
                .map(|&t| words.of(edition_free(tracks[t].album)))
                .collect();
            self.albums[album].edition_free = majority(free.into_iter(), words);
        }
        self.albums[album].edition_free
    }

    /// Whether any two of `members` (albums of one title) could merge: two
    /// servers, and an id to show.
    fn worth_comparing(&self, members: &[usize]) -> bool {
        members.iter().any(|&a| !self.albums[a].id.is_empty())
            && members
                .iter()
                .any(|&a| self.albums[a].source != self.albums[members[0]].source)
    }

    /// Records `albums` (and the merged albums they already belong to) as
    /// one merged album.
    fn join(&mut self, albums: Vec<usize>) {
        let mut members: BTreeSet<usize> = BTreeSet::new();
        for a in albums {
            match self.group_of[a] {
                Some(g) => members.extend(std::mem::take(&mut self.groups[g])),
                None => {
                    members.insert(a);
                }
            }
        }
        let members: Vec<usize> = members.into_iter().collect();
        let g = self.groups.len();
        for &a in &members {
            self.group_of[a] = Some(g);
        }
        self.groups.push(members);
    }

    /// For each track, the index of a track whose album id it shows, or
    /// `None` to keep its own: the merged albums' most preferred id, ties
    /// broken by the id itself.
    pub fn adopted(&self) -> Vec<Option<u32>> {
        let mut adopted = vec![None; self.tracks.len()];
        for group in self.groups.iter().filter(|g| g.len() > 1) {
            let Some(canonical) = group
                .iter()
                .filter(|&&a| !self.albums[a].id.is_empty())
                .min_by(|&&x, &&y| {
                    let (x, y) = (&self.albums[x], &self.albums[y]);
                    x.rank
                        .cmp(&y.rank)
                        .then_with(|| x.id.encode_utf16().cmp(y.id.encode_utf16()))
                })
            else {
                continue;
            };
            let shown = self.albums[*canonical].tracks[0] as u32;
            for &a in group {
                for &t in &self.albums[a].tracks {
                    adopted[t] = Some(shown);
                }
            }
        }
        adopted
    }
}

/// The non-empty title number most of `titles` hold, the smallest text on a
/// tie; 0 when every one is empty.
fn majority(titles: impl Iterator<Item = u32>, words: &Words) -> u32 {
    let mut counts: HashMap<u32, usize> = HashMap::new();
    for title in titles.filter(|&t| t != 0) {
        *counts.entry(title).or_default() += 1;
    }
    counts
        .into_iter()
        .max_by(|&(x, nx), &(y, ny)| nx.cmp(&ny).then_with(|| words.text(y).cmp(words.text(x))))
        .map_or(0, |(title, _)| title)
}

/// The artist words that name an album: the words its album artists share
/// when its tracks have one, else the words every track that names an artist
/// shares. Empty when they share none, which keeps the album from merging.
fn label<'a>(
    tracks: &[AlbumTrack<'a>],
    members: &[usize],
    words: &mut Words<'a>,
) -> BTreeSet<String> {
    let album_artists = shared_words(members.iter().map(|&t| tracks[t].album_artist), words);
    if !album_artists.is_empty() {
        return album_artists;
    }
    shared_words(members.iter().map(|&t| tracks[t].artist), words)
}

/// The artist words every non-empty one of `texts` holds. Tracks of one
/// album mostly repeat one name, so each distinct one is read once.
fn shared_words<'a>(
    texts: impl Iterator<Item = &'a str>,
    words: &mut Words<'a>,
) -> BTreeSet<String> {
    let mut seen: HashSet<u32> = HashSet::new();
    let mut last: Option<&str> = None;
    let mut shared: Option<BTreeSet<String>> = None;
    for text in texts {
        if text.trim().is_empty() || last == Some(text) {
            continue;
        }
        last = Some(text);
        if !seen.insert(words.of(text)) {
            continue;
        }
        let mine = words.artist(text);
        if mine.is_empty() {
            continue;
        }
        shared = Some(match shared {
            None => mine,
            Some(so_far) => so_far.intersection(&mine).cloned().collect(),
        });
    }
    shared.unwrap_or_default()
}

/// Whether two albums name the same artist: known, and the same words.
fn same_artist(a: &ServerAlbum, b: &ServerAlbum) -> bool {
    match (&a.label, &b.label) {
        (Some(x), Some(y)) => !x.is_empty() && x == y,
        _ => false,
    }
}

/// The groups of `members` to merge: albums connected through `linked`, kept
/// only when every album in the group is linked to every other. A group
/// that isn't (one album that could join two) stays apart, whole.
fn components(
    albums: &[ServerAlbum],
    members: &[usize],
    linked: impl Fn(&[ServerAlbum], usize, usize) -> bool,
) -> Vec<Vec<usize>> {
    let n = members.len();
    let mut seen = vec![false; n];
    let mut groups = Vec::new();
    for start in 0..n {
        if seen[start] {
            continue;
        }
        seen[start] = true;
        let mut component = vec![start];
        let mut next = 0;
        while next < component.len() {
            let x = component[next];
            next += 1;
            for (y, seen_y) in seen.iter_mut().enumerate() {
                if !*seen_y && linked(albums, members[x], members[y]) {
                    *seen_y = true;
                    component.push(y);
                }
            }
        }
        if component.len() < 2 {
            continue;
        }
        let complete = component.iter().enumerate().all(|(k, &x)| {
            component[k + 1..]
                .iter()
                .all(|&y| linked(albums, members[x], members[y]))
        });
        let sources: HashSet<u32> = component
            .iter()
            .map(|&x| albums[members[x]].source)
            .collect();
        if complete && sources.len() == component.len() {
            groups.push(component.into_iter().map(|x| members[x]).collect());
        }
    }
    groups
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track<'a>(
        source: u32,
        album_id: &'a str,
        album: &'a str,
        artist: &'a str,
    ) -> AlbumTrack<'a> {
        AlbumTrack {
            source,
            rank: source,
            album_id,
            album,
            artist,
            album_artist: "",
        }
    }

    #[test]
    fn sets_editions_aside() {
        assert_eq!(
            edition_free("Abbey Road (2019 Remaster) [Deluxe]"),
            "Abbey Road"
        );
        assert_eq!(edition_free("Abbey Road - 2019 Remaster"), "Abbey Road");
        assert_eq!(edition_free("25 (Deluxe Edition)  "), "25");
        assert_eq!(edition_free("Hello (Live)"), "Hello (Live)");
        assert_eq!(
            edition_free("Fearless (Taylor's Version)"),
            "Fearless (Taylor's Version)"
        );
        assert_eq!(edition_free("(Deluxe)"), "(Deluxe)");
        assert_eq!(edition_free("Live - In Paris"), "Live - In Paris");
        assert_eq!(edition_free("Odd ) bracket"), "Odd ) bracket");
        assert_eq!(edition_free("Ünïcode [Édition Deluxe]"), "Ünïcode");
        assert_eq!(edition_free(""), "");
    }

    #[test]
    fn a_leading_the_names_the_same_artist() {
        let mut main = track(0, "jellyfin:1", "Abbey Road", "The Beatles");
        main.album_artist = "The Beatles";
        let tracks = [main, track(1, "subsonic:1", "Abbey Road", "Beatles")];
        assert_eq!(merge(&tracks), vec![Some(0), Some(0)]);
        // `The The` is an artist too: its name keeps a word.
        let mut words = Words::new();
        assert_eq!(words.artist("The The"), BTreeSet::from(["the".to_owned()]));
        assert_eq!(words.artist("The"), BTreeSet::from(["the".to_owned()]));
    }

    #[test]
    fn the_order_tracks_arrive_in_changes_nothing() {
        let tracks = [
            track(0, "jellyfin:1", "Album", "Artist"),
            track(0, "jellyfin:1", "Album (typo)", "Artist"),
            track(1, "subsonic:1", "Album", "Artist feat. Guest"),
            track(1, "subsonic:1", "Album", "Artist"),
        ];
        let ids = |tracks: &[AlbumTrack]| -> Vec<Option<String>> {
            merge(tracks)
                .iter()
                .map(|a| a.map(|t| tracks[t as usize].album_id.to_owned()))
                .collect()
        };
        let forward = ids(&tracks);
        assert_eq!(forward, vec![Some("jellyfin:1".to_owned()); 4]);
        let mut reversed = tracks;
        reversed.reverse();
        let mut backward = ids(&reversed);
        backward.reverse();
        assert_eq!(backward, forward);
    }

    #[test]
    fn merges_one_album_held_by_two_servers() {
        let mut main = track(0, "jellyfin:ram", "Random Access Memories", "Daft Punk");
        main.album_artist = "Daft Punk";
        let tracks = [
            main,
            track(1, "subsonic:200", "Random Access Memories", "Daft Punk"),
            track(
                1,
                "subsonic:200",
                "random access memories",
                "Daft Punk feat. Pharrell",
            ),
        ];
        assert_eq!(merge(&tracks), vec![Some(0), Some(0), Some(0)]);
    }

    #[test]
    fn the_preferred_server_names_the_album() {
        let mut tracks = [
            track(0, "jellyfin:ram", "Album", "Artist"),
            track(1, "subsonic:200", "Album", "Artist"),
        ];
        tracks[0].rank = 5;
        assert_eq!(merge(&tracks), vec![Some(1), Some(1)]);
    }

    #[test]
    fn never_merges_two_albums_of_one_server() {
        let tracks = [
            track(0, "jellyfin:1", "Greatest Hits", "Queen"),
            track(0, "jellyfin:2", "Greatest Hits", "Queen"),
        ];
        assert_eq!(merge(&tracks), vec![None, None]);
    }

    #[test]
    fn leaves_an_ambiguous_match_apart() {
        let tracks = [
            track(0, "jellyfin:1", "Greatest Hits", "Queen"),
            track(0, "jellyfin:2", "Greatest Hits", "Queen"),
            track(1, "subsonic:1", "Greatest Hits", "Queen"),
        ];
        assert_eq!(merge(&tracks), vec![None, None, None]);
    }

    #[test]
    fn needs_the_same_title_and_a_known_shared_artist() {
        let tracks = [
            track(0, "jellyfin:1", "25", "Adele"),
            track(1, "subsonic:1", "25 (Deluxe)", "Adele"),
            track(0, "jellyfin:2", "Hits", "Someone"),
            track(1, "subsonic:2", "Hits", "Someone Else Entirely"),
            track(0, "jellyfin:3", "Now 100", "A"),
            track(0, "jellyfin:3", "Now 100", "B"),
            track(1, "subsonic:3", "Now 100", "A"),
            track(1, "subsonic:3", "Now 100", "B"),
        ];
        // The compilation shares no artist across its tracks: it stays apart
        // too.
        assert_eq!(merge(&tracks), vec![None; 8]);
    }

    #[test]
    fn a_server_without_album_ids_joins_by_name() {
        let tracks = [
            track(0, "jellyfin:1", "Album", "Artist"),
            track(2, "", "Album", "Artist"),
            track(2, "", "Album", "Artist"),
        ];
        assert_eq!(merge(&tracks), vec![Some(0), Some(0), Some(0)]);
        // With no id anywhere there is nothing to adopt.
        assert_eq!(merge(&tracks[1..]), vec![None, None]);
    }

    #[test]
    fn untitled_albums_never_merge() {
        let tracks = [
            track(0, "jellyfin:1", "", "Artist"),
            track(1, "subsonic:1", " ", "Artist"),
        ];
        assert_eq!(merge(&tracks), vec![None, None]);
    }

    #[test]
    fn numbers_merged_albums() {
        let tracks = [
            track(0, "jellyfin:1", "A", "X"),
            track(1, "subsonic:1", "A", "X"),
            track(0, "jellyfin:2", "B", "Y"),
            track(1, "subsonic:2", "B", "Y"),
            track(0, "jellyfin:3", "C", "Z"),
        ];
        let adopted = merge(&tracks);
        assert_eq!(
            merged_album_of(&tracks, &adopted),
            vec![Some(0), Some(0), Some(1), Some(1), None]
        );
    }
}
