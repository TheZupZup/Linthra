//! What the playlists' sync decides (`SyncedPlaylistRepository`,
//! lib/data/repositories/): how a server's answer folds into the
//! playlists, what an edit does to a song list, how old bare ids are
//! re-keyed, and what a sign-out leaves.
//!
//! Dart holds the playlists, the turn every change waits in, the pushes
//! and creates in flight and the store: it says which playlists were
//! edited, pushed or merged by another refresh meanwhile, and builds the
//! playlists these decisions describe, in their order, so new ids and
//! times are handed out as they were (test/fixtures/playlist_sync_cases.txt).
//!
//! Songs are UTF-16 code units, exactly as Dart has them.

use std::collections::{HashMap, HashSet};

/// A song, a remote id or an account, as UTF-16 code units.
pub type Key = Vec<u16>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    Local,
    Jellyfin,
    Subsonic,
}

/// A playlist as a merge or a clear sees it.
#[derive(Debug, Clone)]
pub struct Entry {
    pub source: Source,
    pub owner: Option<Key>,
    pub remote_id: Option<Key>,
    /// A rename or membership push for it is still out.
    pub pushing: bool,
    /// When another refresh's merge left it as it is: that merge's fetch.
    pub merged_by: Option<i64>,
    /// Created or edited since the fetch went out.
    pub edited: bool,
    pub name: Key,
    pub tracks: Vec<Key>,
    /// Synced, with no error kept.
    pub clean: bool,
    /// Its create failed (or never answered), so it has no server id.
    pub failed_create: bool,
}

/// A server playlist in an answer.
#[derive(Debug, Clone)]
pub struct Remote {
    pub remote_id: Key,
    pub name: Key,
    pub tracks: Vec<Key>,
}

/// What becomes of a playlist.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Keep,
    Drop,
    /// Kept as a device playlist: it never reached its server.
    AsDevice,
    /// The server's copy (this answer's playlist at the index) adopted;
    /// `changed` false when it already matched.
    Adopt {
        remote: usize,
        changed: bool,
    },
    /// Kept, and its failed create is sent again.
    Retry,
}

/// A merge's plan: an action for each playlist in order, then the answer's
/// playlists to import, in order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MergePlan {
    pub actions: Vec<Action>,
    pub imports: Vec<usize>,
    pub changed: bool,
}

/// What a merge is asked.
pub struct Merge<'a> {
    pub source: Source,
    pub account: &'a Key,
    pub answer: &'a [Remote],
    /// Listed, but their songs couldn't be read.
    pub unread: &'a [Key],
    /// The playlists when the fetch went out: source, remote id, owner.
    pub before: &'a [(Source, Option<Key>, Option<Key>)],
    pub fetch: i64,
    /// A create for this source and account is still out.
    pub creating: bool,
    /// Server playlists deleted here, for this source and account: the
    /// remote id, and the last fetch sent before the delete settled (none
    /// while it is out).
    pub deletes: &'a [(Key, Option<i64>)],
}

/// Folds one source's answer into `current` (see `_mergeRemote`): the
/// server is the truth for synced playlists, as of the fetch.
///
/// Another account's playlists go first: one bound to a server playlist is
/// dropped, one that never reached a server becomes a device playlist. A
/// playlist a push is out for, or edited since the fetch went out (unless
/// it was last set by another refresh's merge whose fetch is older), or
/// listed but unreadable, is kept as it is. One missing from the answer was
/// deleted on the server. What is new on the server is imported, but not
/// while a create is out (it may be this answer's copy of it), nor one this
/// source had when the fetch went out (deleted during it), nor one deleted
/// here that the answer may predate.
///
/// A playlist whose create failed is created again, unless the server lists
/// a playlist nothing here is bound to with its name and exactly its songs:
/// that is the create, which landed after all (its answer timed out), and
/// it is adopted rather than imported as a second copy. One that differs in
/// any way may be a playlist of the server's own, so it is never taken.
pub fn plan_merge(current: &[Entry], m: &Merge) -> MergePlan {
    let server: HashMap<&Key, usize> = m
        .answer
        .iter()
        .enumerate()
        .map(|(i, r)| (&r.remote_id, i))
        .collect();
    let mut known: HashSet<Key> = m
        .before
        .iter()
        .filter(|(source, remote_id, owner)| {
            *source == m.source
                && remote_id.is_some()
                && owner.as_ref().is_none_or(|o| o == m.account)
        })
        .filter_map(|(_, remote_id, _)| remote_id.clone())
        .collect();
    let unread: HashSet<&Key> = m.unread.iter().collect();
    // Bound here already, even if only since the fetch went out: never the
    // copy of a failed create. Another account's are about to go, and say
    // nothing of this account's server.
    let mut taken: HashSet<&Key> = current
        .iter()
        .filter(|p| p.source == m.source)
        .filter(|p| p.owner.as_ref().is_none_or(|o| o == m.account))
        .filter_map(|p| p.remote_id.as_ref())
        .collect();
    let mut changed = false;
    let mut actions = Vec::with_capacity(current.len());
    for p in current {
        if p.source != m.source {
            actions.push(Action::Keep);
            continue;
        }
        let mine = p.owner.as_ref() == Some(m.account);
        if !mine && (p.owner.is_some() || p.remote_id.is_none()) {
            changed = true;
            actions.push(if p.remote_id.is_none() {
                Action::AsDevice
            } else {
                Action::Drop
            });
            continue;
        }
        let Some(remote_id) = &p.remote_id else {
            actions.push(failed_create(p, m, &known, &mut taken));
            if matches!(actions.last(), Some(Action::Adopt { .. })) {
                changed = true;
            }
            continue;
        };
        known.insert(remote_id.clone());
        if p.pushing {
            actions.push(Action::Keep);
            continue;
        }
        match p.merged_by {
            // Last set by another refresh, whose answer is newer.
            Some(fetch) if fetch > m.fetch => {
                actions.push(Action::Keep);
                continue;
            }
            Some(_) => {}
            None if p.edited => {
                actions.push(Action::Keep);
                continue;
            }
            None => {}
        }
        if unread.contains(remote_id) {
            actions.push(Action::Keep);
            continue;
        }
        let Some(&i) = server.get(remote_id) else {
            changed = true;
            actions.push(Action::Drop);
            continue;
        };
        let r = &m.answer[i];
        let same = p.name == r.name && p.tracks == r.tracks && p.clean && mine;
        if !same {
            changed = true;
        }
        actions.push(Action::Adopt {
            remote: i,
            changed: !same,
        });
    }
    let mut imports = Vec::new();
    for (i, r) in m.answer.iter().enumerate() {
        if m.creating || taken.contains(&r.remote_id) || !known.insert(r.remote_id.clone()) {
            continue;
        }
        let deleted = m.deletes.iter().find(|(id, _)| *id == r.remote_id);
        if let Some((_, settled)) = deleted {
            if settled.is_none_or(|s| m.fetch <= s) {
                continue;
            }
        }
        imports.push(i);
        changed = true;
    }
    MergePlan {
        actions,
        imports,
        changed,
    }
}

/// What becomes of `p`, one of this account's playlists with no server id:
/// kept, unless its create failed and nothing is in the way of settling it.
/// Not while a create is out (it may be that one), a push is queued for it,
/// or it changed since the fetch went out (the answer may predate it).
fn failed_create<'a>(
    p: &Entry,
    m: &Merge<'a>,
    known: &HashSet<Key>,
    taken: &mut HashSet<&'a Key>,
) -> Action {
    if !p.failed_create || m.creating || p.pushing || p.edited {
        return Action::Keep;
    }
    let landed = m.answer.iter().position(|r| {
        r.name == p.name
            && r.tracks == p.tracks
            && !known.contains(&r.remote_id)
            && !taken.contains(&r.remote_id)
    });
    match landed {
        Some(i) => {
            taken.insert(&m.answer[i].remote_id);
            Action::Adopt {
                remote: i,
                changed: true,
            }
        }
        None => Action::Retry,
    }
}

/// What a sign-out does to each playlist: `source`'s (every server's when
/// none) synced playlists go, but one that never reached its server stays
/// as a device playlist. None when nothing changes.
pub fn plan_clear(current: &[(Source, bool)], source: Option<Source>) -> Option<Vec<Action>> {
    let mut changed = false;
    let actions = current
        .iter()
        .map(|(s, bound)| {
            if *s == Source::Local || source.is_some_and(|c| c != *s) {
                return Action::Keep;
            }
            changed = true;
            if *bound {
                Action::Drop
            } else {
                Action::AsDevice
            }
        })
        .collect();
    changed.then_some(actions)
}

/// Whether `uri` lands in a song list that already holds `present`: a
/// song is added once, and an empty one never. Marks it present when it
/// does.
fn lands<'a>(uri: &'a Key, present: &mut HashSet<&'a Key>) -> bool {
    !uri.is_empty() && present.insert(uri)
}

/// `tracks` with `uris` added at the end, each once and none empty, and
/// the ones added.
pub fn add_tracks(tracks: &[Key], uris: &[Key]) -> (Vec<Key>, Vec<Key>) {
    let mut present: HashSet<&Key> = tracks.iter().collect();
    let mut updated = tracks.to_vec();
    let mut added = Vec::new();
    for uri in uris {
        if !lands(uri, &mut present) {
            continue;
        }
        updated.push(uri.clone());
        added.push(uri.clone());
    }
    (updated, added)
}

impl Source {
    /// The uri scheme a synced playlist of this source takes, so it stays
    /// what its server holds; none for a device playlist, which takes any
    /// source's songs.
    pub fn scheme(self) -> Option<&'static str> {
        match self {
            Source::Local => None,
            Source::Jellyfin => Some("jellyfin:"),
            Source::Subsonic => Some("subsonic:"),
        }
    }

    /// Whether a playlist of this source can hold `uri`.
    pub fn takes(self, uri: &[u16]) -> bool {
        self.scheme().is_none_or(|scheme| {
            let mut units = uri.iter();
            scheme.encode_utf16().all(|c| units.next() == Some(&c))
        })
    }
}

/// What adding songs to a playlist would do, as positions in the offered
/// list, in its order.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AddPlan {
    /// The offered songs the playlist's source allows: what is sent to the
    /// repository.
    pub addable: Vec<usize>,
    /// The addable songs that land (see `add_tracks`): not already in the
    /// playlist, not offered earlier, not empty.
    pub added: Vec<usize>,
}

/// What adding `offered` to a playlist of `source` holding `songs` would
/// do, for the sheet and a drop alike (`PlaylistAddPlan`,
/// lib/features/playlists/). Songs are provider-namespaced uris, so
/// `subsonic:101` lands in a playlist holding `jellyfin:101`.
pub fn plan_add(source: Source, songs: &[Key], offered: &[Key]) -> AddPlan {
    let mut present: HashSet<&Key> = songs.iter().collect();
    let mut plan = AddPlan::default();
    for (i, uri) in offered.iter().enumerate() {
        if !source.takes(uri) {
            continue;
        }
        plan.addable.push(i);
        if lands(uri, &mut present) {
            plan.added.push(i);
        }
    }
    plan
}

/// Whether a playlist of `source` takes any of `offered`: what a drop
/// target asks while a drag hovers. Songs already there still count, a
/// drop of them is a harmless no-op.
pub fn accepts(source: Source, offered: &[Key]) -> bool {
    offered.iter().any(|uri| source.takes(uri))
}

/// Where `uri` stood in `tracks`, and `tracks` without it.
pub fn remove_track(tracks: &[Key], uri: &Key) -> (Vec<i64>, Vec<Key>) {
    let positions = tracks
        .iter()
        .enumerate()
        .filter(|(_, t)| *t == uri)
        .map(|(i, _)| i64::try_from(i).unwrap_or(i64::MAX))
        .collect();
    let kept = tracks.iter().filter(|t| *t != uri).cloned().collect();
    (positions, kept)
}

/// `tracks` with `uri` put back at `positions`, lowest first, each held to
/// the list; none when it is there already.
pub fn restore_track(tracks: &[Key], uri: &Key, positions: &[i64]) -> Option<Vec<Key>> {
    if tracks.contains(uri) {
        return None;
    }
    let mut updated = tracks.to_vec();
    let mut sorted = positions.to_vec();
    sorted.sort_unstable();
    for position in sorted {
        let at = usize::try_from(position.max(0))
            .unwrap_or(usize::MAX)
            .min(updated.len());
        updated.insert(at, uri.clone());
    }
    Some(updated)
}

/// How many copies of the song at `index` come before it.
pub fn copies_before(songs: &[Key], index: usize) -> usize {
    let Some(song) = songs.get(index) else {
        return 0;
    };
    songs.iter().take(index).filter(|s| *s == song).count()
}

/// The index of the `copy`th copy of `song` (from 0), or the last copy
/// when there are fewer, or none.
pub fn index_of_copy(songs: &[Key], song: &Key, copy: usize) -> Option<usize> {
    let mut seen = 0;
    let mut last = None;
    for (i, s) in songs.iter().enumerate() {
        if s != song {
            continue;
        }
        if seen == copy {
            return Some(i);
        }
        seen += 1;
        last = Some(i);
    }
    last
}

fn clamp(value: i64, max: usize) -> usize {
    usize::try_from(value.max(0)).unwrap_or(usize::MAX).min(max)
}

/// `stored` with the song shown at `from` (in `shown`, the order the person
/// saw) moved to `to` there: found by identity in `stored`, and put next to
/// the song it now follows, or before the one it now precedes (see
/// `playlistWithMove`). None when `from` isn't shown or the song isn't
/// stored.
pub fn with_move(stored: &[Key], shown: &[Key], from: i64, to: i64) -> Option<Vec<Key>> {
    let from = usize::try_from(from).ok().filter(|f| *f < shown.len())?;
    let moved = shown.get(from)?.clone();
    let mut after = shown.to_vec();
    after.remove(from);
    let slot = clamp(to, after.len());
    after.insert(slot, moved.clone());
    let mut ids = stored.to_vec();
    let at = index_of_copy(&ids, &moved, copies_before(shown, from))?;
    ids.remove(at);
    let mut insert_at = None;
    if slot > 0 {
        let before = &after[slot - 1];
        if let Some(i) = index_of_copy(&ids, before, copies_before(&after, slot - 1)) {
            insert_at = Some(i + 1);
        }
    } else {
        insert_at = Some(0);
    }
    if insert_at.is_none() && slot + 1 < after.len() {
        let next = &after[slot + 1];
        let mut rest = after.clone();
        rest.remove(slot);
        insert_at = index_of_copy(&ids, next, copies_before(&rest, slot));
    }
    let insert_at = insert_at.unwrap_or_else(|| slot.min(ids.len()));
    ids.insert(insert_at, moved);
    Some(ids)
}

/// `tracks` with the song at `old_index` moved to `new_index`, as a
/// reorderable list reports it (a downward move one past the slot), or
/// none when that moves nothing. With `shown`, the indices are in the order
/// the person saw (see [with_move]).
pub fn reordered(
    tracks: &[Key],
    old_index: i64,
    new_index: i64,
    shown: Option<&[Key]>,
) -> Option<Vec<Key>> {
    let target = if new_index > old_index {
        new_index - 1
    } else {
        new_index
    };
    if let Some(shown) = shown {
        let moved = with_move(tracks, shown, old_index, target)?;
        return (moved != tracks).then_some(moved);
    }
    let old = usize::try_from(old_index)
        .ok()
        .filter(|o| *o < tracks.len())?;
    let target = clamp(target, tracks.len() - 1);
    if target == old {
        return None;
    }
    let mut ids = tracks.to_vec();
    let moved = ids.remove(old);
    ids.insert(target, moved);
    Some(ids)
}

/// `tracks` with each entry re-keyed by `rekey`, or none when nothing
/// changed. Two different entries made one are collapsed, the first staying
/// where it was; a song already listed twice stays twice.
pub fn rekeyed(tracks: &[Key], rekey: impl Fn(&Key) -> Key) -> Option<Vec<Key>> {
    let mut changed = false;
    let mut first_from: HashMap<Key, Key> = HashMap::new();
    let mut result = Vec::with_capacity(tracks.len());
    for id in tracks {
        let mapped = rekey(id);
        if &mapped != id {
            changed = true;
        }
        let first = first_from
            .entry(mapped.clone())
            .or_insert_with(|| id.clone());
        if first == id {
            result.push(mapped);
        } else {
            changed = true;
        }
    }
    changed.then_some(result)
}

/// The catalog, for re-keying old bare ids: every song's uri, and for each
/// bare remote id the uri of the one song that has it (none when several
/// do).
pub struct Catalog {
    pub uris: HashSet<Key>,
    pub owners: HashMap<Key, Option<Key>>,
}

impl Catalog {
    /// From the catalog's songs, as (id, uri): a device song's id is its uri.
    pub fn new(songs: &[(Key, Key)]) -> Self {
        let mut owners: HashMap<Key, Option<Key>> = HashMap::new();
        for (id, uri) in songs {
            if id == uri {
                continue;
            }
            let owner = if owners.contains_key(id) {
                None
            } else {
                Some(uri.clone())
            };
            owners.insert(id.clone(), owner);
        }
        Catalog {
            uris: songs.iter().map(|(_, uri)| uri.clone()).collect(),
            owners,
        }
    }
}

/// A playlist's songs with old bare ids re-keyed to uris (see `rekeyed`):
/// one already under a server `schemes` is left; a synced playlist's are
/// its server's (`source_scheme`); a device playlist's adopt the one
/// catalog song that has them, or are left.
pub fn migrated(
    tracks: &[Key],
    schemes: &[Key],
    source_scheme: Option<&Key>,
    catalog: &Catalog,
) -> Option<Vec<Key>> {
    rekeyed(tracks, |id| {
        if schemes.iter().any(|s| id.starts_with(s)) {
            return id.clone();
        }
        if let Some(scheme) = source_scheme {
            let mut uri = scheme.clone();
            uri.extend_from_slice(id);
            return uri;
        }
        if catalog.uris.contains(id) {
            return id.clone();
        }
        catalog
            .owners
            .get(id)
            .cloned()
            .flatten()
            .unwrap_or_else(|| id.clone())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn k(s: &str) -> Key {
        s.encode_utf16().collect()
    }

    fn ks(v: &[&str]) -> Vec<Key> {
        v.iter().map(|s| k(s)).collect()
    }

    #[test]
    fn a_synced_playlist_takes_only_its_server_s_songs() {
        let offered = ks(&["file:///a.mp3", "jellyfin:1", "subsonic:1", "plex:1"]);
        let plan = plan_add(Source::Jellyfin, &[], &offered);
        assert_eq!(plan.addable, vec![1]);
        assert_eq!(plan.added, vec![1]);
        assert_eq!(plan_add(Source::Subsonic, &[], &offered).addable, vec![2]);
        let local = plan_add(Source::Local, &[], &offered);
        assert_eq!(local.addable, vec![0, 1, 2, 3]);
        assert_eq!(local.added, vec![0, 1, 2, 3]);
        // The scheme is the whole prefix, case and all.
        assert!(!accepts(
            Source::Jellyfin,
            &ks(&["Jellyfin:1", "jellyfin", " jellyfin:1"])
        ));
        assert!(accepts(Source::Jellyfin, &ks(&["jellyfin:"])));
    }

    #[test]
    fn an_add_counts_each_song_once_by_its_uri() {
        let songs = ks(&["jellyfin:101", "x", "x"]);
        let offered = ks(&["subsonic:101", "x", "y", "y", "jellyfin:101"]);
        let plan = plan_add(Source::Local, &songs, &offered);
        assert_eq!(plan.addable, vec![0, 1, 2, 3, 4]);
        assert_eq!(plan.added, vec![0, 2]);
        // The repository's add lands exactly those.
        let (_, added) = add_tracks(&songs, &offered);
        assert_eq!(added, ks(&["subsonic:101", "y"]));
    }

    #[test]
    fn nothing_offered_or_nothing_taken_plans_nothing() {
        assert_eq!(
            plan_add(Source::Local, &ks(&["a"]), &[]),
            AddPlan::default()
        );
        assert!(!accepts(Source::Local, &[]));
        let plan = plan_add(Source::Subsonic, &[], &ks(&["jellyfin:1", "file:///a"]));
        assert_eq!(plan, AddPlan::default());
        // An empty uri can be offered to a device playlist, but never lands.
        let plan = plan_add(Source::Local, &[], &[Vec::new(), k("a")]);
        assert_eq!(plan.addable, vec![0, 1]);
        assert_eq!(plan.added, vec![1]);
    }

    #[test]
    fn a_move_finds_the_song_shown() {
        // The person saw [b, a, b] and dragged the second b to the front.
        let stored = ks(&["a", "b", "b", "c"]);
        assert_eq!(
            with_move(&stored, &ks(&["b", "a", "b"]), 2, 0),
            Some(ks(&["b", "a", "b", "c"]))
        );
        assert_eq!(
            reordered(&ks(&["a", "b", "c"]), 0, 3, None),
            Some(ks(&["b", "c", "a"]))
        );
        assert_eq!(reordered(&ks(&["a", "b", "c"]), 1, 2, None), None);
        assert_eq!(reordered(&ks(&["a"]), 3, 0, None), None);
    }

    #[test]
    fn a_rekey_collapses_only_what_it_merged() {
        let tracks = ks(&["1", "subsonic:1", "x", "x"]);
        let rekey = |id: &Key| {
            if *id == k("1") {
                k("subsonic:1")
            } else {
                id.clone()
            }
        };
        assert_eq!(rekeyed(&tracks, rekey), Some(ks(&["subsonic:1", "x", "x"])));
        assert_eq!(rekeyed(&tracks, |id| id.clone()), None);
    }

    #[test]
    fn restore_puts_each_copy_back_in_place() {
        assert_eq!(
            restore_track(&ks(&["a", "c"]), &k("b"), &[5, -1, 1]),
            Some(ks(&["b", "b", "a", "c", "b"]))
        );
        assert_eq!(restore_track(&ks(&["a", "b"]), &k("b"), &[0]), None);
    }

    #[test]
    fn another_account_s_playlists_give_way() {
        let entry = |owner: Option<&str>, remote: Option<&str>| Entry {
            source: Source::Subsonic,
            owner: owner.map(k),
            remote_id: remote.map(k),
            pushing: false,
            merged_by: None,
            edited: false,
            name: k("n"),
            tracks: vec![],
            clean: true,
            failed_create: false,
        };
        let account = k("a");
        let answer = vec![Remote {
            remote_id: k("s1"),
            name: k("n"),
            tracks: vec![],
        }];
        let plan = plan_merge(
            &[
                entry(Some("b"), Some("s9")),
                entry(Some("b"), None),
                entry(Some("a"), Some("s1")),
            ],
            &Merge {
                source: Source::Subsonic,
                account: &account,
                answer: &answer,
                unread: &[],
                before: &[],
                fetch: 1,
                creating: false,
                deletes: &[],
            },
        );
        assert_eq!(
            plan.actions,
            vec![
                Action::Drop,
                Action::AsDevice,
                Action::Adopt {
                    remote: 0,
                    changed: false
                }
            ]
        );
        assert!(plan.imports.is_empty());
        assert!(plan.changed);
    }

    fn synced(name: &str, clean: bool, merged_by: Option<i64>) -> Entry {
        Entry {
            source: Source::Subsonic,
            owner: Some(k("a")),
            remote_id: Some(k("s1")),
            pushing: false,
            merged_by,
            edited: true,
            name: k(name),
            tracks: vec![],
            clean,
            failed_create: false,
        }
    }

    fn merge_one(entry: Entry, fetch: i64) -> MergePlan {
        let account = k("a");
        let answer = vec![Remote {
            remote_id: k("s1"),
            name: k("n"),
            tracks: vec![],
        }];
        plan_merge(
            &[entry],
            &Merge {
                source: Source::Subsonic,
                account: &account,
                answer: &answer,
                unread: &[],
                before: &[],
                fetch,
                creating: false,
                deletes: &[],
            },
        )
    }

    #[test]
    fn a_failed_sync_is_cleared_by_the_same_copy() {
        let adopt = |changed| Action::Adopt { remote: 0, changed };
        // Set by another refresh's merge of an older (or the same) fetch:
        // this answer applies; of a newer one, it is kept.
        assert_eq!(
            merge_one(synced("n", false, Some(3)), 3).actions,
            vec![adopt(true)]
        );
        assert_eq!(
            merge_one(synced("n", true, Some(3)), 3).actions,
            vec![adopt(false)]
        );
        assert_eq!(
            merge_one(synced("n", true, Some(4)), 3).actions,
            vec![Action::Keep]
        );
    }

    fn failed(name: &str, tracks: &[&str]) -> Entry {
        Entry {
            source: Source::Subsonic,
            owner: Some(k("a")),
            remote_id: None,
            pushing: false,
            merged_by: None,
            edited: false,
            name: k(name),
            tracks: ks(tracks),
            clean: false,
            failed_create: true,
        }
    }

    fn remote(id: &str, name: &str, tracks: &[&str]) -> Remote {
        Remote {
            remote_id: k(id),
            name: k(name),
            tracks: ks(tracks),
        }
    }

    fn merge_with(current: &[Entry], answer: &[Remote], creating: bool) -> MergePlan {
        let account = k("a");
        plan_merge(
            current,
            &Merge {
                source: Source::Subsonic,
                account: &account,
                answer,
                unread: &[],
                before: &[],
                fetch: 1,
                creating,
                deletes: &[],
            },
        )
    }

    #[test]
    fn a_failed_create_is_sent_again() {
        let plan = merge_with(&[failed("Mix", &["x"])], &[], false);
        assert_eq!(plan.actions, vec![Action::Retry]);
        assert!(!plan.changed);
    }

    #[test]
    fn a_create_that_landed_is_adopted_not_imported() {
        // The server made it but its answer timed out: same name, same songs,
        // and no id here yet.
        let plan = merge_with(
            &[failed("Mix", &["x", "y"])],
            &[remote("s9", "Mix", &["x", "y"])],
            false,
        );
        assert_eq!(
            plan.actions,
            vec![Action::Adopt {
                remote: 0,
                changed: true
            }]
        );
        assert!(plan.imports.is_empty());
        assert!(plan.changed);
    }

    #[test]
    fn a_server_playlist_that_differs_is_never_taken() {
        // Same name, other songs: it may be the server's own playlist.
        let plan = merge_with(
            &[failed("Mix", &["x", "y"])],
            &[
                remote("s9", "Mix", &["x"]),
                remote("s8", "mix", &["x", "y"]),
            ],
            false,
        );
        assert_eq!(plan.actions, vec![Action::Retry]);
        assert_eq!(plan.imports, vec![0, 1]);
    }

    #[test]
    fn a_server_playlist_is_taken_once() {
        let plan = merge_with(
            &[failed("Mix", &["x"]), failed("Mix", &["x"])],
            &[remote("s9", "Mix", &["x"])],
            false,
        );
        assert_eq!(
            plan.actions,
            vec![
                Action::Adopt {
                    remote: 0,
                    changed: true
                },
                Action::Retry
            ]
        );
        assert!(plan.imports.is_empty());
    }

    #[test]
    fn a_playlist_already_bound_is_not_the_copy_of_a_failed_create() {
        let mut bound = synced("Mix", true, None);
        bound.remote_id = Some(k("s9"));
        bound.edited = false;
        bound.tracks = ks(&["x"]);
        let plan = merge_with(
            &[failed("Mix", &["x"]), bound],
            &[remote("s9", "Mix", &["x"])],
            false,
        );
        assert_eq!(plan.actions[0], Action::Retry);
        assert_eq!(
            plan.actions[1],
            Action::Adopt {
                remote: 0,
                changed: false
            }
        );
    }

    #[test]
    fn another_account_s_server_id_does_not_hold_back_an_import() {
        // Bob's server uses the id Alice's playlist had, and Alice's goes.
        let mut alices = synced("Mix", true, None);
        alices.owner = Some(k("b"));
        alices.edited = false;
        let plan = merge_with(&[alices], &[remote("s1", "Bob's", &[])], false);
        assert_eq!(plan.actions, vec![Action::Drop]);
        assert_eq!(plan.imports, vec![0]);
    }

    #[test]
    fn a_playlist_already_bound_is_not_imported_again() {
        let mut bound = synced("Mix", true, None);
        bound.edited = false;
        let plan = merge_with(&[bound], &[remote("s1", "n", &[])], false);
        assert!(plan.imports.is_empty());
    }

    #[test]
    fn a_playlist_deleted_since_the_fetch_is_not_the_copy_of_a_failed_create() {
        // s9 was bound here when the fetch went out and is gone now: the
        // answer's copy of it is that playlist's, not the failed create's.
        let account = k("a");
        let before = vec![(Source::Subsonic, Some(k("s9")), Some(k("a")))];
        let answer = vec![remote("s9", "Mix", &["x"])];
        let plan = plan_merge(
            &[failed("Mix", &["x"])],
            &Merge {
                source: Source::Subsonic,
                account: &account,
                answer: &answer,
                unread: &[],
                before: &before,
                fetch: 1,
                creating: false,
                deletes: &[],
            },
        );
        assert_eq!(plan.actions, vec![Action::Retry]);
        assert!(plan.imports.is_empty());
    }

    #[test]
    fn a_failed_create_waits_while_anything_could_still_settle_it() {
        let answer = [remote("s9", "Mix", &["x"])];
        // A create is out: the answer may hold its copy.
        let plan = merge_with(&[failed("Mix", &["x"])], &answer, true);
        assert_eq!(plan.actions, vec![Action::Keep]);
        // A push is queued for it, or it changed since the fetch went out.
        for change in [
            |e: &mut Entry| e.pushing = true,
            |e: &mut Entry| e.edited = true,
        ] {
            let mut entry = failed("Mix", &["x"]);
            change(&mut entry);
            let plan = merge_with(&[entry], &answer, false);
            assert_eq!(plan.actions, vec![Action::Keep]);
        }
    }

    #[test]
    fn a_playlist_with_no_id_that_did_not_fail_is_left_alone() {
        let mut entry = failed("Mix", &["x"]);
        entry.failed_create = false;
        let plan = merge_with(&[entry], &[remote("s9", "Mix", &["x"])], false);
        assert_eq!(plan.actions, vec![Action::Keep]);
        assert_eq!(plan.imports, vec![0]);
    }

    #[test]
    fn a_device_song_in_the_catalog_keeps_its_uri() {
        // "x" is a device song's path, and a server song's bare id too.
        let catalog = Catalog::new(&[
            (k("x"), k("x")),
            (k("x"), k("subsonic:x")),
            (k("7"), k("jellyfin:7")),
        ]);
        assert_eq!(
            migrated(&ks(&["x", "7", "plex:1"]), &ks(&["plex:"]), None, &catalog),
            Some(ks(&["x", "jellyfin:7", "plex:1"]))
        );
    }
}
