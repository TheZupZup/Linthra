//! What a file on a WebDAV server is called in the library, going by where it
//! is: `Artist/Album/01 - Title.flac`, as the scan of local folders reads it.

use super::date;
use super::path::DavPath;
use crate::hash::sha256_hex;
use crate::scan::mapper::name_parts;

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
    pub track_number: Option<i64>,
    pub disc_number: Option<i64>,
    /// When the file last changed, in seconds since 1970.
    pub modified: Option<i64>,
}

/// The song at `path`, found below the folder `root`.
pub fn from_path(path: &DavPath, root: &DavPath, modified: Option<&str>) -> Song {
    let below = path.below(root).unwrap_or_else(|| path.clone());
    let mut names = below.names();
    let file = names.pop().unwrap_or_default();
    let mut folders = names.iter().rev().map(|name| name.trim());
    let mut album = folders.next();
    let mut disc_number = None;
    // `Album/CD 2/01.flac` is an album in two folders.
    if let (Some(disc), true) = (album.and_then(disc), names.len() > 1) {
        disc_number = Some(disc);
        album = folders.next();
    }
    let given = |name: Option<&str>| name.filter(|n| !n.is_empty()).map(str::to_owned);
    let (track_number, title) = name_parts(without_extension(&file));
    let uri = format!("{SCHEME}{}", path.as_str());
    let mut id = sha256_hex(path.as_str().as_bytes());
    id.truncate(ID_LENGTH);
    Song {
        id,
        uri,
        title,
        artist: given(folders.next()),
        album: given(album),
        track_number,
        disc_number,
        modified: modified.and_then(date::seconds),
    }
}

/// The disc a folder called `CD1`, `Disc 2` or `disk_03` is.
fn disc(folder: &str) -> Option<i64> {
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

    fn song(path: &str, root: &str) -> Song {
        let path = DavPath::parse(path).expect("a path");
        from_path(&path, &DavPath::parse(root).expect("a path"), None)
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
