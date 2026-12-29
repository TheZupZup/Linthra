//! What a file on a WebDAV server is called in the library: what its tags say,
//! and for the rest where it is, `Artist/Album/01 - Title.flac`. The rules are
//! those of a song on this device ([crate::scan::mapper]), so one that is in
//! both places is seen as the same.

use super::cover;
use super::date;
use super::index::File;
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use crate::hash::sha256_hex;
use crate::scan::documents::{is_audio_mime_type, is_supported};
use crate::scan::mapper::{self, Metadata};

/// How a song's uri starts. What follows is its path below the server's
/// address, so moving the server to another address, or taking the music from
/// another of its folders, leaves every song the same one.
pub const SCHEME: &str = "webdav:";

/// How much of the digest names a song. The id becomes a file name, so it
/// can't be the path; this much never collides.
const ID_LENGTH: usize = 32;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Song {
    pub id: String,
    pub uri: String,
    pub title: String,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub track_number: Option<i64>,
    pub disc_number: Option<i64>,
    /// Zero until its tags are read.
    pub duration_micros: i64,
    /// When the file last changed, in seconds since 1970.
    pub modified: Option<i64>,
    /// See [super::cover::reference].
    pub cover: Option<String>,
}

/// The song in `file`, found below the folder `root`. Its tags are empty
/// until they are read.
pub fn found(file: &File, root: &DavPath) -> Song {
    let (path, tags) = (&file.path, &file.tags);
    let below = path.below(root).unwrap_or_else(|| path.clone());
    let mut names = below.names();
    let name = names.pop().unwrap_or_default();
    let mut folders = names.iter().rev().map(|name| name.trim());
    let mut album = folders.next();
    let mut disc_number = None;
    // `Album/CD 2/01.flac` is an album in two folders.
    if let (Some(disc), true) = (album.and_then(disc), names.len() > 1) {
        disc_number = Some(disc);
        album = folders.next();
    }
    let given = |name: Option<&str>| name.filter(|n| !n.is_empty()).map(str::to_owned);
    let named = mapper::build(
        without_extension(&name),
        &Metadata {
            title: tags.title.as_deref(),
            artist: tags.artist.as_deref(),
            album: tags.album.as_deref(),
            album_artist: tags.album_artist.as_deref(),
            album_id: None,
            track_number: tags.track_number,
            duration_us: tags.duration_micros,
        },
        given(folders.next()),
        given(album),
    );
    let uri = format!("{SCHEME}{}", path.as_str());
    let mut id = sha256_hex(path.as_str().as_bytes());
    id.truncate(ID_LENGTH);
    Song {
        id,
        uri,
        title: named.title,
        artist: named.artist,
        album: named.album,
        album_artist: named.album_artist,
        track_number: named.track_number,
        disc_number: tags.disc_number.or(disc_number),
        duration_micros: named.duration_us,
        modified: file.modified.as_deref().and_then(date::seconds),
        cover: file.cover.clone(),
    }
}

/// The songs directly in `folder`, by file name: what can be said of them
/// without looking into them. Their cover is the image next to them.
pub fn next_to_each_other(listing: &Listing, folder: &DavPath, root: &DavPath) -> Vec<Song> {
    let image = cover::pick(listing.children.iter()).map(|image| {
        let path = folder.join(&image.path);
        cover::reference(path.as_str(), &cover::version_of(image))
    });
    let mut files: Vec<_> = listing
        .children
        .iter()
        .filter(|file| {
            let kind = file.content_type.as_deref();
            !file.is_folder && (is_supported(&file.path.name()) || is_audio_mime_type(kind))
        })
        .collect();
    files.sort_by_cached_key(|file| file.path.name().to_lowercase());
    let song = |file: &Resource| File {
        path: folder.join(&file.path),
        modified: file.modified.clone(),
        cover: image.clone(),
        ..File::default()
    };
    files.into_iter().map(|f| found(&song(f), root)).collect()
}

/// The disc a folder called `CD1`, `Disc 2` or `disk_03` is.
pub(super) fn disc(folder: &str) -> Option<i64> {
    let folder = folder.to_ascii_lowercase();
    let rest = ["cd", "disc", "disk"]
        .iter()
        .find_map(|word| folder.strip_prefix(word))?;
    let digits = rest.trim_start_matches([' ', '_', '-', '.']);
    let short = (1..=2).contains(&digits.len()) && digits.bytes().all(|b| b.is_ascii_digit());
    if !short {
        return None;
    }
    digits.parse().ok().filter(|n| *n > 0)
}

/// The name may hold a `/` that was escaped, so it isn't read as a path.
fn without_extension(file: &str) -> &str {
    match file.rfind('.') {
        Some(dot) if dot > 0 => &file[..dot],
        _ => file,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tags::AudioTags;

    fn song(path: &str, root: &str) -> Song {
        let file = File {
            path: DavPath::parse(path).expect("a path"),
            ..File::default()
        };
        found(&file, &DavPath::parse(root).expect("a path"))
    }

    #[test]
    fn a_folder_shows_its_songs_by_name_with_the_image_next_to_them() {
        let child = |path: &str, kind: Option<&str>, is_folder| Resource {
            path: DavPath::parse(path).expect("a path"),
            content_type: kind.map(str::to_owned),
            is_folder,
            ..Resource::default()
        };
        let listing = Listing {
            children: vec![
                child("b%20side.FLAC", None, false),
                child("01%20-%20A.mp3", None, false),
                child("cover.jpg", Some("image/jpeg"), false),
                child("Live.mp3", None, true),
                child("notes.txt", Some("text/plain"), false),
                child("voice", Some("audio/ogg"), false),
            ],
            ..Listing::default()
        };
        let folder = DavPath::parse("Music/Bon%20Iver/For%20Emma").expect("a path");
        let root = DavPath::parse("Music").expect("a path");
        let songs = next_to_each_other(&listing, &folder, &root);
        let titles: Vec<&str> = songs.iter().map(|song| song.title.as_str()).collect();
        assert_eq!(titles, ["A", "b side", "voice"]);
        let first = &songs[0];
        // The same as the scan has it.
        assert_eq!(
            first.id,
            song("Music/Bon%20Iver/For%20Emma/01%20-%20A.mp3", "Music").id
        );
        assert_eq!(
            first.uri,
            "webdav:Music/Bon%20Iver/For%20Emma/01%20-%20A.mp3"
        );
        assert_eq!(first.artist.as_deref(), Some("Bon Iver"));
        assert_eq!(first.album.as_deref(), Some("For Emma"));
        let cover = first.cover.as_deref().expect("a cover");
        assert!(cover.starts_with("webdav-cover:Music/Bon%20Iver/For%20Emma/cover.jpg#"));
        // Above the music, folders name nobody.
        let loose = next_to_each_other(&listing, &root, &root);
        assert_eq!((&loose[0].artist, &loose[0].album), (&None, &None));
    }

    #[test]
    fn tags_go_before_folders() {
        let tags = AudioTags {
            title: Some("Flume".into()),
            artist: Some("Bon Iver, S. Carey".into()),
            album_artist: Some("Bon Iver".into()),
            track_number: Some(3),
            duration_micros: Some(219_000_000),
            ..AudioTags::default()
        };
        let file = File {
            path: DavPath::parse("X/For Emma/CD2/01 - x.flac").expect("a path"),
            tags,
            ..File::default()
        };
        let song = found(&file, &DavPath::default());
        assert_eq!(song.title, "Flume");
        assert_eq!(song.artist.as_deref(), Some("Bon Iver"));
        assert_eq!(song.album_artist.as_deref(), Some("Bon Iver"));
        assert_eq!(song.duration_micros, 219_000_000);
        // What they leave open is still told by the folders.
        assert_eq!(song.album.as_deref(), Some("For Emma"));
        assert_eq!((song.track_number, song.disc_number), (Some(3), Some(2)));
        // The names never say which song it is.
        let unread = self::song("X/For Emma/CD2/01 - x.flac", "");
        assert_eq!((song.id, song.uri), (unread.id, unread.uri));
    }

    #[test]
    fn folders_name_the_artist_and_the_album() {
        let flume = song("Music/Bon Iver/For Emma/01 - Flume.flac", "Music");
        assert_eq!(flume.artist.as_deref(), Some("Bon Iver"));
        assert_eq!(flume.album.as_deref(), Some("For Emma"));
        assert_eq!(
            (flume.track_number, flume.title.as_str()),
            (Some(1), "Flume")
        );
        assert_eq!(
            flume.uri,
            "webdav:Music/Bon%20Iver/For%20Emma/01%20-%20Flume.flac"
        );
        // The folder chosen is nobody's album.
        let loose = song("Music/one.mp3", "Music");
        assert_eq!((loose.artist, loose.album), (None, None));
        let single = song("Music/Album/one.mp3", "Music");
        assert_eq!(
            (single.artist, single.album.as_deref()),
            (None, Some("Album"))
        );
    }

    #[test]
    fn discs_of_one_album_stay_one_album() {
        for folder in ["CD2", "Disc 2", "disk_02", "cd-2"] {
            let song = song(&format!("A/B/{folder}/01 x.mp3"), "");
            assert_eq!(song.artist.as_deref(), Some("A"), "{folder}");
            assert_eq!(song.album.as_deref(), Some("B"), "{folder}");
            assert_eq!(song.disc_number, Some(2), "{folder}");
        }
        // Names that only look like one.
        for folder in ["CD", "Disco 2", "cd 0", "CD 1999", "Discovery"] {
            let song = song(&format!("A/{folder}/x.mp3"), "");
            assert_eq!(song.album.as_deref(), Some(folder));
            assert_eq!(song.disc_number, None);
        }
        // Nothing above it: then it is what it is called.
        assert_eq!(song("CD1/x.mp3", "").album.as_deref(), Some("CD1"));
    }

    #[test]
    fn the_same_file_is_the_same_song_whatever_folder_was_chosen() {
        let whole = song("Music/A/B/x.mp3", "");
        let part = song("Music/A/B/x.mp3", "Music/A");
        assert_eq!((&whole.id, &whole.uri), (&part.id, &part.uri));
        assert_eq!(whole.id.len(), 32);
        assert_ne!(whole.id, song("Music/A/B/X.mp3", "").id);
        assert_ne!(song("a-b/x.mp3", "").id, song("a_b/x.mp3", "").id);
    }

    #[test]
    fn an_escaped_slash_is_part_of_a_name() {
        let song = song("AC%2FDC/Live/01 T.N.T. (a%2Fb).mp3", "");
        assert_eq!(song.artist.as_deref(), Some("AC/DC"));
        assert_eq!(song.title, "T.N.T. (a/b)");
    }

    #[test]
    fn nothing_in_a_uri_looks_like_a_query() {
        let song = song("a%3Fapi_key=1&b%23c.mp3", "");
        assert!(!song.uri.contains(['?', '&', '#', '=']), "{}", song.uri);
    }
}
