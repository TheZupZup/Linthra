//! What a spoken request ("play Nevermind", "play Creep by Radiohead") asks to
//! play, picked from the listener's own library.
//!
//! An assistant sends the words it heard and, when it understood them, the
//! artist, album, title or playlist they name. The named parts are tried
//! first, the most specific of them, then the words on their own: once as
//! they are and once cut at a "by", since assistants often send the whole
//! sentence and nothing else.
//!
//! Names are compared the way the search box compares them: ignoring case and
//! accents, each word starting a word of the name, or within its typos.

use crate::normalize::normalized_tokens;
use crate::search_rank::{name_tier, MatchTier};
use crate::typos::matches_with_typos;

/// What was heard. Empty parts are parts the assistant did not name.
#[derive(Clone, Debug, Default)]
pub struct VoiceRequest {
    pub query: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub playlist: String,
}

/// A song or album, and who it is by (an album artist, a track artist).
#[derive(Clone, Debug, Default)]
pub struct VoiceItem {
    pub name: String,
    pub by: Vec<String>,
}

/// The library to pick from.
#[derive(Clone, Debug, Default)]
pub struct VoiceLibrary {
    pub playlists: Vec<String>,
    pub artists: Vec<String>,
    pub albums: Vec<VoiceItem>,
    pub songs: Vec<VoiceItem>,
}

/// What to play: a position in one of the [VoiceLibrary] lists. The order is
/// which one wins when two match equally well.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum VoicePick {
    Playlist(usize),
    Artist(usize),
    Album(usize),
    Song(usize),
}

/// The word between a title and its artist, in the languages Linthra speaks
/// (after normalizing, so without accents).
const BY: [&str; 6] = ["by", "de", "par", "do", "da", "por"];

/// The best answer to [request] in [library], or None when nothing matches.
pub fn pick(request: &VoiceRequest, library: &VoiceLibrary) -> Option<VoicePick> {
    named(request, library).or_else(|| {
        let words = normalized_tokens(&request.query);
        by_name(&words, library)
            .or_else(|| by_name_and_artist(&words, library))
            .or_else(|| anywhere(&words, &library.songs).map(VoicePick::Song))
    })
}

/// The answer to the parts the assistant named.
fn named(request: &VoiceRequest, library: &VoiceLibrary) -> Option<VoicePick> {
    let title = normalized_tokens(&request.title);
    let artist = normalized_tokens(&request.artist);
    let album = normalized_tokens(&request.album);
    let playlist = normalized_tokens(&request.playlist);
    if !playlist.is_empty() {
        return best_name(&playlist, &library.playlists).map(|(_, i)| VoicePick::Playlist(i));
    }
    if !title.is_empty() {
        return best_item(&title, &artist, &library.songs).map(|(_, i)| VoicePick::Song(i));
    }
    if !album.is_empty() {
        return best_item(&album, &artist, &library.albums).map(|(_, i)| VoicePick::Album(i));
    }
    if !artist.is_empty() {
        return best_name(&artist, &library.artists).map(|(_, i)| VoicePick::Artist(i));
    }
    None
}

/// The one whose own name is closest to [words], of any kind.
fn by_name(words: &[String], library: &VoiceLibrary) -> Option<VoicePick> {
    [
        best_name(words, &library.playlists).map(|(tier, i)| (tier, VoicePick::Playlist(i))),
        best_name(words, &library.artists).map(|(tier, i)| (tier, VoicePick::Artist(i))),
        best_item(words, &[], &library.albums).map(|(tier, i)| (tier, VoicePick::Album(i))),
        best_item(words, &[], &library.songs).map(|(tier, i)| (tier, VoicePick::Song(i))),
    ]
    .into_iter()
    .flatten()
    .min()
    .map(|(_, pick)| pick)
}

/// "Creep by Radiohead": the words before a [BY] name it, those after its
/// artist. The last one is tried first, as a title holds one ("Stand by me")
/// more often than a band does.
fn by_name_and_artist(words: &[String], library: &VoiceLibrary) -> Option<VoicePick> {
    let cuts = (1..words.len().saturating_sub(1))
        .rev()
        .filter(|&at| BY.contains(&words[at].as_str()));
    for at in cuts {
        let (name, artist) = (&words[..at], &words[at + 1..]);
        let found = [
            best_item(name, artist, &library.albums).map(|(tier, i)| (tier, VoicePick::Album(i))),
            best_item(name, artist, &library.songs).map(|(tier, i)| (tier, VoicePick::Song(i))),
        ]
        .into_iter()
        .flatten()
        .min();
        if let Some((_, pick)) = found {
            return Some(pick);
        }
    }
    None
}

/// The first song with every one of [words] in its title or its artists.
fn anywhere(words: &[String], songs: &[VoiceItem]) -> Option<usize> {
    if words.is_empty() {
        return None;
    }
    songs.iter().position(|song| {
        let mut tokens = normalized_tokens(&song.name);
        for by in &song.by {
            tokens.extend(normalized_tokens(by));
        }
        words.iter().all(|word| {
            tokens
                .iter()
                .any(|token| token.starts_with(word.as_str()) || matches_with_typos(word, token))
        })
    })
}

fn best_name(words: &[String], names: &[String]) -> Option<(MatchTier, usize)> {
    names
        .iter()
        .enumerate()
        .map(|(i, name)| (name_tier(words, name), i))
        .filter(|(tier, _)| *tier != MatchTier::Other)
        .min()
}

/// The item closest to [words], among those by [artist] when there is one.
fn best_item(
    words: &[String],
    artist: &[String],
    items: &[VoiceItem],
) -> Option<(MatchTier, usize)> {
    items
        .iter()
        .enumerate()
        .map(|(i, item)| (name_tier(words, &item.name), i))
        .filter(|(tier, i)| {
            *tier != MatchTier::Other
                && (artist.is_empty()
                    || items[*i]
                        .by
                        .iter()
                        .any(|by| name_tier(artist, by) != MatchTier::Other))
        })
        .min()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(name: &str, by: &str) -> VoiceItem {
        VoiceItem {
            name: name.to_string(),
            by: vec![by.to_string()],
        }
    }

    fn library() -> VoiceLibrary {
        VoiceLibrary {
            playlists: vec!["Road trip".into(), "Été".into()],
            artists: vec!["Metallica".into(), "Radiohead".into(), "Beyoncé".into()],
            albums: vec![
                item("Metallica", "Metallica"),
                item("Pablo Honey", "Radiohead"),
                item("Greatest Hits", "Queen"),
                item("Greatest Hits", "ABBA"),
            ],
            songs: vec![
                item("Creep", "TLC"),
                item("Creep", "Radiohead"),
                item("Stand by Me", "Ben E. King"),
                item("Stand by Me", "Oasis"),
                item("Halo", "Beyoncé"),
            ],
        }
    }

    fn said(query: &str) -> Option<VoicePick> {
        let request = VoiceRequest {
            query: query.into(),
            ..Default::default()
        };
        pick(&request, &library())
    }

    #[test]
    fn a_name_on_its_own_finds_what_it_names() {
        assert_eq!(said("road trip"), Some(VoicePick::Playlist(0)));
        assert_eq!(said("Radiohead"), Some(VoicePick::Artist(1)));
        assert_eq!(said("pablo honey"), Some(VoicePick::Album(1)));
        assert_eq!(said("halo"), Some(VoicePick::Song(4)));
    }

    #[test]
    fn an_artist_wins_over_its_self_titled_album() {
        assert_eq!(said("metallica"), Some(VoicePick::Artist(0)));
    }

    #[test]
    fn case_accents_and_typos_are_ignored() {
        assert_eq!(said("BEYONCE"), Some(VoicePick::Artist(2)));
        assert_eq!(said("ete"), Some(VoicePick::Playlist(1)));
        assert_eq!(said("metalica"), Some(VoicePick::Artist(0)));
    }

    #[test]
    fn a_title_and_its_artist_in_one_sentence() {
        assert_eq!(said("creep by radiohead"), Some(VoicePick::Song(1)));
        assert_eq!(said("Creep de Radiohead"), Some(VoicePick::Song(1)));
        assert_eq!(said("greatest hits by abba"), Some(VoicePick::Album(3)));
        assert_eq!(said("creep radiohead"), Some(VoicePick::Song(1)));
    }

    #[test]
    fn a_title_that_holds_a_by_is_still_found() {
        assert_eq!(said("stand by me"), Some(VoicePick::Song(2)));
        assert_eq!(said("stand by me by oasis"), Some(VoicePick::Song(3)));
    }

    #[test]
    fn what_the_assistant_named_comes_before_the_words() {
        let request = VoiceRequest {
            query: "creep radiohead".into(),
            artist: "Radiohead".into(),
            ..Default::default()
        };
        assert_eq!(pick(&request, &library()), Some(VoicePick::Artist(1)));

        let request = VoiceRequest {
            query: "greatest hits abba".into(),
            album: "Greatest Hits".into(),
            artist: "ABBA".into(),
            ..Default::default()
        };
        assert_eq!(pick(&request, &library()), Some(VoicePick::Album(3)));
    }

    #[test]
    fn named_parts_the_library_lacks_fall_back_to_the_words() {
        let request = VoiceRequest {
            query: "halo".into(),
            title: "Halo Theme".into(),
            artist: "Marty O'Donnell".into(),
            ..Default::default()
        };
        assert_eq!(pick(&request, &library()), Some(VoicePick::Song(4)));
    }

    #[test]
    fn nothing_matches_nothing() {
        assert_eq!(said("zzyzx"), None);
        assert_eq!(said(""), None);
        assert_eq!(said("!!!"), None);
        assert_eq!(
            pick(&VoiceRequest::default(), &VoiceLibrary::default()),
            None
        );
    }
}
