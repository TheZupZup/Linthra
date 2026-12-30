//! What a spoken request asks to play, for `MediaBrowserTree`
//! (lib/core/services/media_browser_tree.dart): see `crate::voice_search`.
//!
//! A panic gets the dead-stop answer: nothing matched.

use std::panic::{catch_unwind, AssertUnwindSafe};

use crate::voice_search::{self as voice, VoicePick};

/// The words heard, and the parts of them the assistant named (empty when it
/// did not).
pub struct VoiceSearchRequest {
    pub query: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub playlist: String,
}

/// A song or album, and everyone it is by.
pub struct VoiceSearchItem {
    pub name: String,
    pub by: Vec<String>,
}

pub enum VoiceSearchKind {
    Playlist,
    Artist,
    Album,
    Song,
}

/// What to play: position `index` of the list of its `kind`.
pub struct VoiceSearchPick {
    pub kind: VoiceSearchKind,
    pub index: u32,
}

pub fn voice_search_pick(
    request: VoiceSearchRequest,
    playlists: Vec<String>,
    artists: Vec<String>,
    albums: Vec<VoiceSearchItem>,
    songs: Vec<VoiceSearchItem>,
) -> Option<VoiceSearchPick> {
    let items = |list: Vec<VoiceSearchItem>| -> Vec<voice::VoiceItem> {
        list.into_iter()
            .map(|item| voice::VoiceItem {
                name: item.name,
                by: item.by,
            })
            .collect()
    };
    let library = voice::VoiceLibrary {
        playlists,
        artists,
        albums: items(albums),
        songs: items(songs),
    };
    let request = voice::VoiceRequest {
        query: request.query,
        title: request.title,
        artist: request.artist,
        album: request.album,
        playlist: request.playlist,
    };
    let picked = catch_unwind(AssertUnwindSafe(|| voice::pick(&request, &library)));
    let (kind, index) = match picked.ok().flatten()? {
        VoicePick::Playlist(i) => (VoiceSearchKind::Playlist, i),
        VoicePick::Artist(i) => (VoiceSearchKind::Artist, i),
        VoicePick::Album(i) => (VoiceSearchKind::Album, i),
        VoicePick::Song(i) => (VoiceSearchKind::Song, i),
    };
    Some(VoiceSearchPick {
        kind,
        index: index as u32,
    })
}
