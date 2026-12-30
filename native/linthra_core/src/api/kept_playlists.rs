//! The playlists kept offline, for `lib/features/playlists/kept_playlists.dart`:
//! see `crate::kept_playlists`.
//!
//! A panic asks for nothing: no download, no pin.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::kept_playlists::{self as core, CopyState};

/// A playlist as it is on the device now.
pub struct KeptShown {
    pub id: String,
    pub owner: Option<String>,
    pub remote_id: Option<String>,
    pub songs: Vec<String>,
}

impl KeptShown {
    fn core(self) -> core::Shown {
        core::Shown {
            id: self.id,
            owner: self.owner,
            remote_id: self.remote_id,
            songs: self.songs,
        }
    }
}

/// Where the copy of a song stands.
pub enum KeptCopy {
    Missing,
    Underway,
    Offline,
    Pinned,
}

pub struct KeptSong {
    pub uri: String,
    pub copy: KeptCopy,
}

/// A playlist kept offline, as it is saved.
pub struct KeptMark {
    pub id: String,
    pub owner: Option<String>,
    pub remote_id: Option<String>,
    pub declined: Vec<String>,
    pub pinned: Vec<String>,
    pub missed: u32,
}

/// Positions of the songs to download and to pin.
pub struct KeptSteps {
    pub fetch: Vec<u32>,
    pub pin: Vec<u32>,
}

/// See `kept_playlists::KeptPlaylists`, whose methods these are.
#[frb(opaque)]
pub struct KeptPlaylistsBook(core::KeptPlaylists);

fn positions(at: Vec<usize>) -> Vec<u32> {
    at.into_iter().map(|i| i as u32).collect()
}

impl KeptPlaylistsBook {
    #[frb(sync)]
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        KeptPlaylistsBook(core::KeptPlaylists::default())
    }

    #[frb(sync)]
    pub fn load(&mut self, text: String) {
        fail_safe(|| self.0.load(&text), || ())
    }

    #[frb(sync)]
    pub fn marks(&self) -> Vec<KeptMark> {
        self.0
            .marks()
            .map(|m| KeptMark {
                id: m.id.clone(),
                owner: m.owner.clone(),
                remote_id: m.remote_id.clone(),
                declined: m.declined.iter().cloned().collect(),
                pinned: m.pinned.iter().cloned().collect(),
                missed: m.missed,
            })
            .collect()
    }

    #[frb(sync)]
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    #[frb(sync)]
    pub fn take_changed(&mut self) -> bool {
        self.0.take_changed()
    }

    #[frb(sync)]
    pub fn take_unpin(&mut self) -> Vec<String> {
        self.0.take_unpin()
    }

    #[frb(sync)]
    pub fn new_round(&mut self) {
        self.0.new_round()
    }

    #[frb(sync)]
    pub fn ask_again(&mut self) {
        self.0.ask_again()
    }

    #[frb(sync)]
    pub fn keep(&mut self, playlist: KeptShown) {
        fail_safe(|| self.0.keep(&playlist.core()), || ())
    }

    #[frb(sync)]
    pub fn release(&mut self, id: String) {
        fail_safe(|| self.0.release(&id), || ())
    }

    #[frb(sync)]
    pub fn release_all(&mut self) {
        self.0.release_all()
    }

    #[frb(sync)]
    pub fn decline(&mut self, uri: String) {
        fail_safe(|| self.0.decline(&uri), || ())
    }

    /// The kept ones among `playlists`, as positions.
    #[frb(sync)]
    pub fn follow(&mut self, playlists: Vec<KeptShown>) -> Vec<u32> {
        let playlists: Vec<_> = playlists.into_iter().map(KeptShown::core).collect();
        fail_safe(|| positions(self.0.follow(&playlists)), Vec::new)
    }

    #[frb(sync)]
    pub fn plan(&mut self, songs: Vec<KeptSong>, may_fetch: bool) -> KeptSteps {
        let songs: Vec<_> = songs
            .into_iter()
            .map(|s| core::Song {
                uri: s.uri,
                copy: match s.copy {
                    KeptCopy::Missing => CopyState::Missing,
                    KeptCopy::Underway => CopyState::Underway,
                    KeptCopy::Offline => CopyState::Offline { pinned: false },
                    KeptCopy::Pinned => CopyState::Offline { pinned: true },
                },
            })
            .collect();
        let steps = fail_safe(|| self.0.plan(&songs, may_fetch), core::Steps::default);
        KeptSteps {
            fetch: positions(steps.fetch),
            pin: positions(steps.pin),
        }
    }
}
