use std::collections::{BTreeMap, BTreeSet};

use crate::kept_playlists::{CopyState, KeptPlaylists, Mark, Shown, Song, Steps};

fn device(id: &str, songs: &[&str]) -> Shown {
    Shown {
        id: id.to_owned(),
        songs: songs.iter().map(|s| (*s).to_owned()).collect(),
        ..Shown::default()
    }
}

fn server(id: &str, remote_id: &str, songs: &[&str]) -> Shown {
    Shown {
        owner: Some("me@home".to_owned()),
        remote_id: Some(remote_id.to_owned()),
        ..device(id, songs)
    }
}

fn song(uri: &str, copy: CopyState) -> Song {
    Song {
        uri: uri.to_owned(),
        copy,
    }
}

const MISSING: CopyState = CopyState::Missing;
const UNDERWAY: CopyState = CopyState::Underway;
const SAVED: CopyState = CopyState::Offline { pinned: false };
const PINNED: CopyState = CopyState::Offline { pinned: true };

fn kept(playlists: &[Shown]) -> KeptPlaylists {
    let mut kept = KeptPlaylists::default();
    for playlist in playlists {
        kept.keep(playlist);
    }
    kept.follow(playlists);
    kept
}

/// The marks as Dart writes them.
fn saved(marks: &[Mark]) -> String {
    let list = |uris: &BTreeSet<String>| {
        let quoted: Vec<String> = uris.iter().map(|u| format!("\"{u}\"")).collect();
        format!("[{}]", quoted.join(","))
    };
    let text = |t: &Option<String>| match t {
        Some(t) => format!("\"{t}\""),
        None => "null".to_owned(),
    };
    let entries: Vec<String> = marks
        .iter()
        .map(|m| {
            format!(
                r#"{{"id":"{}","owner":{},"remoteId":{},"declined":{},"pinned":{},"missed":{}}}"#,
                m.id,
                text(&m.owner),
                text(&m.remote_id),
                list(&m.declined),
                list(&m.pinned),
                m.missed
            )
        })
        .collect();
    format!("[{}]", entries.join(","))
}

fn reloaded(kept: &KeptPlaylists) -> KeptPlaylists {
    let marks: Vec<Mark> = kept.marks().cloned().collect();
    let mut again = KeptPlaylists::default();
    again.load(&saved(&marks));
    assert_eq!(again.marks().cloned().collect::<Vec<_>>(), marks);
    again
}

#[test]
fn missing_songs_are_fetched_and_downloaded_ones_protected() {
    let mut kept = kept(&[device("p", &["a", "b", "c", "d"])]);
    let steps = kept.plan(
        &[
            song("a", MISSING),
            song("b", UNDERWAY),
            song("c", SAVED),
            song("d", PINNED),
        ],
        true,
    );
    assert_eq!(
        steps,
        Steps {
            fetch: vec![0],
            pin: vec![2]
        }
    );
}

#[test]
fn a_song_is_asked_for_once_a_round() {
    let mut kept = kept(&[device("p", &["a"])]);
    let songs = [song("a", MISSING)];
    assert!(kept.plan(&songs, false).fetch.is_empty());
    assert_eq!(kept.plan(&songs, true).fetch, [0]);
    assert!(kept.plan(&songs, true).fetch.is_empty());
    kept.new_round();
    assert_eq!(kept.plan(&songs, true).fetch, [0]);
    kept.ask_again();
    assert_eq!(kept.plan(&songs, true).fetch, [0]);
}

#[test]
fn a_song_added_to_the_playlist_is_fetched() {
    let mut kept = kept(&[device("p", &["a"])]);
    kept.follow(&[device("p", &["a", "b"])]);
    let steps = kept.plan(&[song("a", PINNED), song("b", MISSING)], true);
    assert_eq!(steps.fetch, [1]);
}

#[test]
fn a_removed_song_stays_removed_until_it_is_downloaded_by_hand() {
    let mut kept = kept(&[device("p", &["a"])]);
    kept.plan(&[song("a", SAVED)], true);
    kept.decline("a");
    kept.new_round();
    assert_eq!(kept.plan(&[song("a", MISSING)], true), Steps::default());

    let mut kept = reloaded(&kept);
    kept.follow(&[device("p", &["a"])]);
    assert_eq!(kept.plan(&[song("a", MISSING)], true), Steps::default());

    assert_eq!(kept.plan(&[song("a", SAVED)], true).pin, [0]);
    assert_eq!(kept.plan(&[song("a", MISSING)], true).fetch, [0]);
}

#[test]
fn a_song_downloaded_for_one_playlist_stays_refused_for_another() {
    let mut kept = kept(&[device("p", &["a"]), device("q", &["a"])]);
    kept.decline("a");
    kept.follow(&[device("p", &[]), device("q", &["a"])]);
    kept.follow(&[device("p", &["a"]), device("q", &["a"])]);
    assert_eq!(kept.plan(&[song("a", MISSING)], true).fetch, [0]);
    kept.plan(&[song("a", SAVED)], true);
    kept.release("p");
    kept.plan(&[song("a", SAVED)], true);
    kept.new_round();
    assert_eq!(kept.plan(&[song("a", MISSING)], true), Steps::default());
}

#[test]
fn a_removed_song_that_comes_back_to_the_playlist_is_fetched() {
    let mut kept = kept(&[device("p", &["a"])]);
    kept.decline("a");
    kept.follow(&[device("p", &[])]);
    kept.follow(&[device("p", &["a"])]);
    assert_eq!(kept.plan(&[song("a", MISSING)], true).fetch, [0]);
}

#[test]
fn only_our_own_pins_are_undone() {
    let mut kept = kept(&[device("p", &["mine", "theirs"])]);
    let songs = [song("mine", SAVED), song("theirs", PINNED)];
    assert_eq!(kept.plan(&songs, true).pin, [0]);
    kept.release("p");
    assert_eq!(kept.take_unpin(), ["mine"]);
    assert!(kept.is_empty());
    assert!(kept.take_unpin().is_empty());
}

#[test]
fn a_song_the_listener_unpinned_is_not_pinned_again() {
    let mut kept = kept(&[device("p", &["a"])]);
    let songs = [song("a", SAVED)];
    assert_eq!(kept.plan(&songs, true).pin, [0]);
    assert!(kept.plan(&songs, true).pin.is_empty());
    let mut kept = reloaded(&kept);
    kept.follow(&[device("p", &["a"])]);
    assert!(kept.plan(&songs, true).pin.is_empty());
}

#[test]
fn a_shared_song_keeps_its_pin_until_nothing_wants_it() {
    let mut kept = kept(&[device("p", &["a"]), device("q", &["a"])]);
    kept.plan(&[song("a", SAVED)], true);
    kept.release("p");
    assert!(kept.take_unpin().is_empty());
    kept.follow(&[device("q", &[])]);
    assert_eq!(kept.take_unpin(), ["a"]);
}

#[test]
fn a_server_playlist_is_found_again_after_signing_back_in() {
    let mut kept = kept(&[server("local-1", "42", &["a"])]);
    kept.decline("a");
    // Signed out: no playlist of the account at all, for as long as it takes.
    for _ in 0..10 {
        kept.new_round();
        assert!(kept.follow(&[device("p", &[])]).is_empty());
    }
    assert_eq!(kept.follow(&[server("local-9", "42", &["a", "b"])]), [0]);
    let mark = kept.marks().next().unwrap();
    assert_eq!(mark.id, "local-9");
    assert_eq!(mark.declined, BTreeSet::from(["a".to_owned()]));
    let steps = kept.plan(&[song("a", MISSING), song("b", MISSING)], true);
    assert_eq!(steps.fetch, [1]);
}

#[test]
fn another_accounts_playlist_with_the_same_id_is_not_kept() {
    let mut kept = kept(&[server("local-1", "42", &["a"])]);
    let mut other = server("local-2", "42", &["x"]);
    other.owner = Some("someone@home".to_owned());
    assert!(kept.follow(&[other]).is_empty());
    assert_eq!(
        kept.plan(&[song("x", MISSING), song("a", MISSING)], true),
        Steps::default()
    );
}

#[test]
fn a_deleted_playlist_is_let_go() {
    let mut mine = kept(&[device("p", &["a"])]);
    mine.plan(&[song("a", SAVED)], true);
    mine.follow(&[]);
    assert!(mine.is_empty());
    assert_eq!(mine.take_unpin(), ["a"]);

    // A server's only once it was missing for a few rounds in a row.
    let mut theirs = kept(&[server("s", "1", &["a"]), server("t", "2", &[])]);
    theirs.release("t");
    let others = [server("t", "2", &[])];
    let all = [server("s", "1", &["a"]), server("t", "2", &[])];
    for listing in [&others[..], &others[..], &all[..], &others[..], &others[..]] {
        theirs.new_round();
        theirs.follow(listing);
        theirs.follow(listing);
        assert!(!theirs.is_empty());
    }
    theirs.new_round();
    theirs.follow(&others);
    assert!(theirs.is_empty());
}

#[test]
fn a_playlist_created_here_is_known_by_its_server_once_it_has_an_id() {
    let mut created = server("local-1", "", &["a"]);
    created.remote_id = None;
    let mut kept = kept(&[created]);
    kept.follow(&[server("local-1", "7", &["a"])]);
    assert_eq!(kept.follow(&[server("local-5", "7", &["a"])]), [0]);
}

#[test]
fn clearing_every_download_keeps_nothing() {
    let mut kept = kept(&[device("p", &["a"])]);
    kept.plan(&[song("a", SAVED)], true);
    kept.take_changed();
    kept.release_all();
    assert!(kept.is_empty() && kept.take_changed() && kept.take_unpin().is_empty());
}

#[test]
fn only_a_real_change_has_to_be_saved() {
    let shown = [device("p", &["a"])];
    let mut kept = kept(&shown);
    assert!(kept.take_changed());
    kept.follow(&shown);
    kept.plan(&[song("a", MISSING)], true);
    kept.plan(&[song("a", UNDERWAY)], true);
    assert!(!kept.take_changed());
    kept.plan(&[song("a", SAVED)], true);
    assert!(kept.take_changed());
    kept.plan(&[song("a", PINNED)], true);
    assert!(!kept.take_changed());
}

#[test]
fn damaged_marks_are_left_out() {
    for text in ["", "null", "{", "{}", "7", r#""p""#] {
        let mut kept = KeptPlaylists::default();
        kept.load(text);
        assert!(kept.is_empty(), "{text}");
    }
    let mut kept = KeptPlaylists::default();
    kept.load(
        r#"[null, 3, {}, {"id":""}, {"id":5}, {"id":"p","declined":[1,"a",null],"pinned":"b","missed":-4},
            {"id":"p"}, {"id":"q","owner":"","missed":"many","unknown":{}}]"#,
    );
    let marks: Vec<&Mark> = kept.marks().collect();
    assert_eq!(marks.len(), 2);
    assert_eq!(marks[0].declined, BTreeSet::from(["a".to_owned()]));
    assert!(marks[0].pinned.is_empty() && marks[0].missed == 0);
    assert_eq!(marks[1].owner, None);
}

/// xorshift64*: small, seeded, and the same on every machine.
struct Rng(u64);

impl Rng {
    fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % n
    }
}

/// A phone with a few playlists, over a cache that loses, refuses and
/// finishes downloads as it likes. `pins` are the listener's own.
struct Phone {
    playlists: Vec<Shown>,
    copies: BTreeMap<String, CopyState>,
    pins: BTreeSet<String>,
    /// Removed or canceled, and not downloaded by hand since, by playlist.
    refused: BTreeSet<(String, String)>,
}

/// What a playlist goes by whatever its id is today.
fn name(playlist: &Shown) -> String {
    playlist.remote_id.clone().unwrap_or(playlist.id.clone())
}

const SONGS: [&str; 6] = ["a", "b", "c", "d", "e", "f"];

impl Phone {
    fn songs(&self, playlists: &[usize]) -> Vec<Song> {
        let uris: BTreeSet<&String> = playlists
            .iter()
            .flat_map(|at| &self.playlists[*at].songs)
            .collect();
        uris.into_iter()
            .map(|uri| song(uri, self.copies.get(uri).copied().unwrap_or(MISSING)))
            .collect()
    }

    /// One look, as Dart does it.
    fn look(&mut self, kept: &mut KeptPlaylists, seed: u64) {
        let here = kept.follow(&self.playlists);
        let songs = self.songs(&here);
        let steps = kept.plan(&songs, true);
        for uri in kept.take_unpin() {
            assert!(!self.pins.contains(&uri), "seed {seed}: their pin on {uri}");
            if let Some(copy @ CopyState::Offline { .. }) = self.copies.get_mut(&uri) {
                *copy = SAVED;
            }
        }
        for at in steps.pin {
            assert_eq!(songs[at].copy, SAVED, "seed {seed}");
            self.copies.insert(songs[at].uri.clone(), PINNED);
        }
        for at in steps.fetch {
            let uri = &songs[at].uri;
            assert_eq!(songs[at].copy, MISSING, "seed {seed}");
            let wanted = here
                .iter()
                .map(|at| &self.playlists[*at])
                .any(|p| p.songs.contains(uri) && !self.refused.contains(&(name(p), uri.clone())));
            assert!(wanted, "seed {seed}: {uri} refused");
            self.copies.insert(uri.clone(), UNDERWAY);
        }
    }

    fn settle(&mut self) {
        for copy in self.copies.values_mut() {
            if *copy == UNDERWAY {
                *copy = SAVED;
            }
        }
    }
}

fn run(seed: u64) {
    let mut rng = Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let mut phone = Phone {
        playlists: vec![
            device("p", &["a", "b"]),
            server("s", "1", &["b", "c", "d"]),
            server("t", "2", &["d", "e"]),
        ],
        copies: BTreeMap::new(),
        pins: BTreeSet::new(),
        refused: BTreeSet::new(),
    };
    let mut kept = KeptPlaylists::default();
    let mut signed_out: Vec<Shown> = Vec::new();
    for step in 0..60 {
        let uri = SONGS[rng.below(SONGS.len())].to_owned();
        let copy = phone.copies.get(&uri).copied().unwrap_or(MISSING);
        match rng.below(13) {
            0 | 1 if !phone.playlists.is_empty() => {
                let playlist = &phone.playlists[rng.below(phone.playlists.len())];
                // Ticking is asking for all of it, refused songs included.
                let ticked = name(playlist);
                phone.refused.retain(|(name, _)| *name != ticked);
                kept.keep(playlist);
            }
            2 if !phone.playlists.is_empty() => {
                let at = rng.below(phone.playlists.len());
                kept.release(&phone.playlists[at].id);
                // The app undoes its pins right with it.
                phone.look(&mut kept, seed);
            }
            3 if !phone.playlists.is_empty() => {
                let at = rng.below(phone.playlists.len());
                let playlist = &mut phone.playlists[at];
                match playlist.songs.iter().position(|s| *s == uri) {
                    Some(there) => drop(playlist.songs.remove(there)),
                    None => playlist.songs.push(uri.clone()),
                }
                // Out of a playlist and back in is a new wish.
                phone.refused.remove(&(name(playlist), uri));
                phone.look(&mut kept, seed);
            }
            4 => {
                // The app hears of the playlists before the removal.
                phone.look(&mut kept, seed);
                kept.decline(&uri);
                phone.copies.remove(&uri);
                phone.pins.remove(&uri);
                for playlist in phone.playlists.iter().chain(&signed_out) {
                    if playlist.songs.contains(&uri) {
                        phone.refused.insert((name(playlist), uri.clone()));
                    }
                }
            }
            5 if copy != UNDERWAY => {
                // By hand, and it goes through before the next look. One
                // refused for a playlist that is away has to be seen first.
                let here = kept.follow(&phone.playlists);
                let seen = here
                    .iter()
                    .any(|at| phone.playlists[*at].songs.contains(&uri));
                if !seen && kept.marks().any(|m| m.declined.contains(&uri)) {
                    continue;
                }
                let wanted = here.iter().map(|at| &phone.playlists[*at]).any(|p| {
                    p.songs.contains(&uri) && !phone.refused.contains(&(name(p), uri.clone()))
                });
                phone
                    .copies
                    .insert(uri.clone(), if copy == MISSING { SAVED } else { copy });
                phone.look(&mut kept, seed);
                // While a playlist wants it anyway, nothing tells it was
                // asked for by hand, and the others' refusal stands.
                if !wanted && copy == MISSING {
                    phone.refused.retain(|(_, refused)| *refused != uri);
                }
            }
            6 if copy == SAVED => {
                // Pinned by hand, when it isn't one the keeper pinned.
                if !kept.marks().any(|m| m.pinned.contains(&uri)) {
                    phone.copies.insert(uri.clone(), PINNED);
                    phone.pins.insert(uri);
                }
            }
            7 if copy == UNDERWAY => {
                phone
                    .copies
                    .insert(uri, if rng.below(2) == 0 { SAVED } else { MISSING });
                phone.look(&mut kept, seed);
            }
            8 if copy != UNDERWAY && !phone.pins.contains(&uri) => {
                // Lost on its own: the file is gone.
                phone.copies.remove(&uri);
                phone.look(&mut kept, seed);
            }
            9 => {
                // Out, or back in under new ids.
                if signed_out.is_empty() {
                    let (gone, stay) = std::mem::take(&mut phone.playlists)
                        .into_iter()
                        .partition(|p| p.owner.is_some());
                    phone.playlists = stay;
                    signed_out = gone;
                } else {
                    for mut playlist in std::mem::take(&mut signed_out) {
                        playlist.id = format!("{}-{step}", playlist.remote_id.as_ref().unwrap());
                        phone.playlists.push(playlist);
                    }
                }
                phone.look(&mut kept, seed);
            }
            10 => kept.new_round(),
            11 => {
                kept.follow(&phone.playlists);
                kept.plan(&[], false);
                let left = kept.take_unpin();
                kept = reloaded(&kept);
                for uri in left {
                    if !phone.pins.contains(&uri) && phone.copies.get(&uri) == Some(&PINNED) {
                        phone.copies.insert(uri, SAVED);
                    }
                }
                phone.look(&mut kept, seed);
            }
            _ => phone.look(&mut kept, seed),
        }
    }

    // Once the downloads go through, everything wanted is there, and safe.
    for playlist in std::mem::take(&mut signed_out) {
        phone.playlists.push(playlist);
    }
    for _ in 0..2 {
        kept.new_round();
        phone.look(&mut kept, seed);
        phone.settle();
    }
    phone.look(&mut kept, seed);
    for at in kept.follow(&phone.playlists) {
        for uri in &phone.playlists[at].songs {
            let copy = phone.copies.get(uri).copied().unwrap_or(MISSING);
            let refused = phone
                .refused
                .contains(&(name(&phone.playlists[at]), uri.clone()));
            // One lost and downloaded again between two looks reads as one
            // the listener unpinned.
            let unpinned = copy == SAVED && kept.marks().any(|m| m.pinned.contains(uri));
            assert!(
                copy == PINNED || refused || unpinned,
                "seed {seed}: {uri} is {copy:?}"
            );
        }
    }

    // And once nothing is kept, only the listener's pins are left.
    let ids: Vec<String> = kept.marks().map(|m| m.id.clone()).collect();
    for id in ids {
        kept.release(&id);
    }
    phone.look(&mut kept, seed);
    for (uri, copy) in &phone.copies {
        assert_eq!(
            *copy == PINNED,
            phone.pins.contains(uri),
            "seed {seed}: {uri} is {copy:?}"
        );
    }
}

/// `KEPT_RUNS=300000` with `--release` looks further.
#[test]
fn random_runs_keep_what_was_asked_and_nothing_else() {
    let runs = std::env::var("KEPT_RUNS")
        .ok()
        .and_then(|n| n.parse().ok())
        .unwrap_or(3000);
    for seed in 1..=runs {
        run(seed);
    }
}
