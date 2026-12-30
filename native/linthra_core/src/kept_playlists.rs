//! The playlists the listener keeps offline, and what that asks of the
//! offline cache: which of their songs to download, which copies to protect
//! from the cache limit ("Keep offline", as a pin), and which to let go.
//!
//! - A song the listener removed, or whose download they canceled, isn't
//!   fetched again for that playlist. Downloading it by hand takes that back.
//! - A song is asked for once per round, so one that can't be downloaded
//!   isn't asked for in a loop. Dart starts a round when it is worth asking
//!   again (the app comes back, the network does, the limit moves).
//! - Only the pins made here are ever undone here: a copy the listener pinned
//!   stays pinned, and one they unpinned isn't pinned again.
//! - Nothing is ever deleted. A song that leaves its playlist, or whose
//!   playlist is no longer kept, stays downloaded like any other download.
//!
//! A server's playlists leave the device when it is signed out, and come back
//! with other ids. A mark waits for its playlist then, and knows it by its
//! account and its id on the server.

use std::collections::{BTreeSet, HashSet};

use crate::subsonic::json::{self, Value};

/// How many rounds a server's playlist has to be missing, while others of its
/// account are there, before its mark goes. One absence may only be a listing
/// that couldn't be read whole.
const MISSED_ROUNDS: u32 = 3;

/// A playlist as it is on the device now.
#[derive(Debug, Clone, Default)]
pub struct Shown {
    pub id: String,
    /// The account it belongs to and its id there, for a server's playlist.
    pub owner: Option<String>,
    pub remote_id: Option<String>,
    pub songs: Vec<String>,
}

/// Where the copy of a song stands.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CopyState {
    /// Not downloaded, or its download failed.
    Missing,
    /// Downloading, or waiting to.
    Underway,
    Offline {
        pinned: bool,
    },
}

/// A song of a kept playlist that can be downloaded now.
#[derive(Debug, Clone)]
pub struct Song {
    pub uri: String,
    pub copy: CopyState,
}

/// A playlist kept offline, as it is saved.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Mark {
    pub id: String,
    pub owner: Option<String>,
    pub remote_id: Option<String>,
    /// Songs the listener doesn't want downloaded for it.
    pub declined: BTreeSet<String>,
    /// Songs pinned for it.
    pub pinned: BTreeSet<String>,
    pub missed: u32,
}

#[derive(Debug)]
struct Kept {
    mark: Mark,
    /// Its songs now, or none while its playlist isn't on the device.
    songs: Option<HashSet<String>>,
}

/// What to do now. Positions are those of the songs handed over.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Steps {
    pub fetch: Vec<usize>,
    pub pin: Vec<usize>,
}

#[derive(Debug, Default)]
pub struct KeptPlaylists {
    kept: Vec<Kept>,
    /// Songs asked for in this round.
    asked: HashSet<String>,
    /// Songs no playlist wants whose copy is gone: one that comes back was
    /// downloaded by hand.
    gone: HashSet<String>,
    /// A round started, and the missing playlists aren't counted for it yet.
    count_missing: bool,
    /// Pins to undo.
    unpin: Vec<String>,
    /// Something to save changed.
    changed: bool,
}

impl KeptPlaylists {
    /// Takes in the saved marks. Text that doesn't read keeps nothing
    /// offline, and an entry that doesn't is left out.
    pub fn load(&mut self, text: &str) {
        let Some(Value::Array(entries)) = json::parse(text) else {
            return;
        };
        for entry in &entries {
            let Some(mark) = read(entry) else { continue };
            if !self.kept.iter().any(|k| k.mark.id == mark.id) {
                self.kept.push(Kept { mark, songs: None });
            }
        }
    }

    pub fn marks(&self) -> impl Iterator<Item = &Mark> {
        self.kept.iter().map(|k| &k.mark)
    }

    pub fn is_empty(&self) -> bool {
        self.kept.is_empty()
    }

    /// Whether something to save changed since the last ask.
    pub fn take_changed(&mut self) -> bool {
        std::mem::take(&mut self.changed)
    }

    /// The pins to undo since the last ask.
    pub fn take_unpin(&mut self) -> Vec<String> {
        std::mem::take(&mut self.unpin)
    }

    /// Asks again for what couldn't be downloaded.
    pub fn new_round(&mut self) {
        self.asked.clear();
        self.count_missing = true;
    }

    /// Forgets what was asked for, since that was stopped before it was.
    pub fn ask_again(&mut self) {
        self.asked.clear();
    }

    /// Keeps `playlist` offline from now on, every song of it.
    pub fn keep(&mut self, playlist: &Shown) {
        self.asked.clear();
        self.changed = true;
        let songs = Some(playlist.songs.iter().cloned().collect());
        if let Some(kept) = self.kept.iter_mut().find(|k| k.mark.id == playlist.id) {
            kept.mark.declined.clear();
            kept.songs = songs;
            return;
        }
        self.kept.push(Kept {
            mark: Mark {
                id: playlist.id.clone(),
                owner: playlist.owner.clone(),
                remote_id: playlist.remote_id.clone(),
                ..Mark::default()
            },
            songs,
        });
    }

    /// Stops keeping the playlist `id` offline.
    pub fn release(&mut self, id: &str) {
        let Some(at) = self.kept.iter().position(|k| k.mark.id == id) else {
            return;
        };
        let gone = self.kept.remove(at);
        self.changed = true;
        self.let_go(gone.mark.pinned);
    }

    /// The listener is clearing every download: nothing is kept any more,
    /// or it would all come back.
    pub fn release_all(&mut self) {
        self.changed |= !self.kept.is_empty();
        self.kept.clear();
        self.unpin.clear();
        self.asked.clear();
        self.gone.clear();
    }

    /// The listener removed the download of `uri`, or canceled it.
    pub fn decline(&mut self, uri: &str) {
        self.gone.insert(uri.to_owned());
        for kept in &mut self.kept {
            // A playlist that is away may well hold it.
            if kept.songs.as_ref().is_none_or(|songs| songs.contains(uri)) {
                self.changed |= kept.mark.declined.insert(uri.to_owned());
            }
            self.changed |= kept.mark.pinned.remove(uri);
        }
    }

    /// Follows the playlists on the device now, and answers which of them
    /// are kept, as positions.
    pub fn follow(&mut self, playlists: &[Shown]) -> Vec<usize> {
        let count_missing = std::mem::take(&mut self.count_missing);
        let mut found: Vec<Option<usize>> = self
            .kept
            .iter()
            .map(|k| playlists.iter().position(|p| p.id == k.mark.id))
            .collect();
        // Back under another id. Never one another mark has already.
        for at in 0..found.len() {
            let mark = &self.kept[at].mark;
            if found[at].is_some() || mark.owner.is_none() || mark.remote_id.is_none() {
                continue;
            }
            let back = playlists
                .iter()
                .position(|p| p.owner == mark.owner && p.remote_id == mark.remote_id);
            if back.is_some() && !found.contains(&back) {
                found[at] = back;
            }
        }
        let mut gone = Vec::new();
        for (kept, found) in self.kept.iter_mut().zip(&found) {
            let mark = &mut kept.mark;
            let Some(playlist) = found.map(|at| &playlists[at]) else {
                kept.songs = None;
                if mark.owner.is_none() || mark.remote_id.is_none() {
                    // A device playlist only goes when it is deleted.
                    gone.push(mark.id.clone());
                } else if count_missing && playlists.iter().any(|p| p.owner == mark.owner) {
                    mark.missed += 1;
                    self.changed = true;
                    if mark.missed >= MISSED_ROUNDS {
                        gone.push(mark.id.clone());
                    }
                }
                continue;
            };
            if mark.id != playlist.id
                || mark.owner != playlist.owner
                || mark.remote_id != playlist.remote_id
                || mark.missed != 0
            {
                mark.id.clone_from(&playlist.id);
                mark.owner.clone_from(&playlist.owner);
                mark.remote_id.clone_from(&playlist.remote_id);
                mark.missed = 0;
                self.changed = true;
            }
            kept.songs = Some(playlist.songs.iter().cloned().collect());
        }
        for id in gone {
            self.release(&id);
        }
        self.forget_songs_that_left();
        found.sort_unstable();
        found.into_iter().flatten().collect()
    }

    fn forget_songs_that_left(&mut self) {
        let mut left = BTreeSet::new();
        for kept in &mut self.kept {
            let Some(songs) = &kept.songs else { continue };
            let before = kept.mark.declined.len();
            kept.mark.declined.retain(|uri| songs.contains(uri));
            self.changed |= kept.mark.declined.len() != before;
            let (stay, leave) = std::mem::take(&mut kept.mark.pinned)
                .into_iter()
                .partition(|uri| songs.contains(uri));
            kept.mark.pinned = stay;
            left.append(&mut { leave });
        }
        self.changed |= !left.is_empty();
        self.let_go(left);
    }

    /// The pins of `uris` go, but for a song another kept playlist wants:
    /// its pin is that one's from now on.
    fn let_go(&mut self, uris: BTreeSet<String>) {
        for uri in uris {
            match self.kept.iter_mut().find(|k| k.wants(&uri)) {
                Some(heir) => {
                    heir.mark.pinned.insert(uri);
                }
                None => self.unpin.push(uri),
            }
        }
    }

    /// What the songs of the kept playlists need. `songs` holds each song
    /// once. Nothing is fetched while `may_fetch` is false.
    pub fn plan(&mut self, songs: &[Song], may_fetch: bool) -> Steps {
        let mut steps = Steps::default();
        for (at, song) in songs.iter().enumerate() {
            let uri = &song.uri;
            let wanted = self.kept.iter().any(|k| k.wants(uri));
            if wanted {
                self.gone.remove(uri);
            }
            match song.copy {
                CopyState::Underway => {}
                CopyState::Missing => {
                    // A copy that is gone took its pin with it.
                    for kept in &mut self.kept {
                        self.changed |= kept.mark.pinned.remove(uri);
                    }
                    if !wanted {
                        self.gone.insert(uri.clone());
                    } else if may_fetch && self.asked.insert(uri.clone()) {
                        steps.fetch.push(at);
                    }
                }
                CopyState::Offline { pinned } => {
                    // Here again though no playlist asked for it: downloaded by
                    // hand after all.
                    if !wanted && self.gone.remove(uri) {
                        for kept in &mut self.kept {
                            self.changed |= kept.mark.declined.remove(uri);
                        }
                    }
                    if pinned || self.kept.iter().any(|k| k.mark.pinned.contains(uri)) {
                        continue;
                    }
                    if let Some(kept) = self.kept.iter_mut().find(|k| k.wants(uri)) {
                        kept.mark.pinned.insert(uri.clone());
                        self.changed = true;
                        steps.pin.push(at);
                    }
                }
            }
        }
        steps
    }
}

impl Kept {
    fn wants(&self, uri: &str) -> bool {
        self.songs.as_ref().is_some_and(|songs| songs.contains(uri))
            && !self.mark.declined.contains(uri)
    }
}

fn read(entry: &Value) -> Option<Mark> {
    let text = |key: &str| {
        entry
            .get(key)
            .and_then(Value::as_str)
            .filter(|t| !t.is_empty())
            .map(str::to_owned)
    };
    let texts = |key: &str| match entry.get(key) {
        Some(Value::Array(items)) => items
            .iter()
            .filter_map(Value::as_str)
            .map(str::to_owned)
            .collect(),
        _ => BTreeSet::new(),
    };
    Some(Mark {
        id: text("id")?,
        owner: text("owner"),
        remote_id: text("remoteId"),
        declined: texts("declined"),
        pinned: texts("pinned"),
        missed: match entry.get("missed") {
            Some(Value::Int(n)) => u32::try_from(*n).unwrap_or(0),
            _ => 0,
        },
    })
}
