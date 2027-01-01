//! The folders of the local library, one level at a time, out of where its
//! songs are. Nothing is read from the disk: the scan already found every
//! song, and a folder without one isn't worth showing.

use super::roots;

/// Between a folder's root and the way down to it, in its id. No path can
/// hold it.
const DOWN: char = '\0';

/// What `CueTrackUri` (lib/core/sources/local/) puts after a file a CUE sheet
/// splits, with the sheet and `:track` after it.
const CUE: &str = "#linthra-cue=";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Folder {
    pub id: String,
    pub name: String,
}

/// The folders right under one, and the positions of the songs in it.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Level {
    pub folders: Vec<Folder>,
    pub songs: Vec<u32>,
}

/// Opens `folder`: a music folder as it was selected, or the id of one found
/// under it. Names are sorted as people read them, 2 before 10.
pub fn open(folder: &str, uris: &[String]) -> Level {
    let (root, down) = folder.split_once(DOWN).unwrap_or((folder, ""));
    let inside: Vec<&str> = down.split('/').filter(|part| !part.is_empty()).collect();
    let root_of = Root::new(root);

    let mut folders: Vec<String> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let mut songs: Vec<(SortKey, u32, u32)> = Vec::new();
    for (position, uri) in uris.iter().enumerate() {
        let (file, track) = split_cue(uri);
        let Some(path) = root_of.path_to(file) else {
            continue;
        };
        let parts: Vec<&str> = path.split('/').filter(|part| !part.is_empty()).collect();
        if parts.len() <= inside.len() || parts[..inside.len()] != inside[..] {
            continue;
        }
        let name = parts[inside.len()];
        if parts.len() == inside.len() + 1 {
            songs.push((sort_key(name), track, position as u32));
        } else if seen.insert(name.to_owned()) {
            folders.push(name.to_owned());
        }
    }

    folders.sort_by_cached_key(|name| sort_key(name));
    songs.sort();
    Level {
        folders: folders
            .into_iter()
            .map(|name| Folder {
                id: match inside.is_empty() {
                    true => format!("{root}{DOWN}{name}"),
                    false => format!("{root}{DOWN}{}/{name}", inside.join("/")),
                },
                name,
            })
            .collect(),
        songs: songs.into_iter().map(|(.., position)| position).collect(),
    }
}

/// The name of a music folder, for the top of the page once it is open.
pub fn name(root: &str) -> String {
    let path = match roots::kind(root) {
        roots::Kind::FilesystemPath => roots::normalize_path(root),
        _ => tree_document(root).unwrap_or_default(),
    };
    // `primary:` is the whole storage: that says more than nothing.
    path.rsplit(['/', ':'])
        .find(|part| !part.is_empty())
        .unwrap_or(root)
        .to_owned()
}

/// A selected music folder, and what is needed to place a song under it.
enum Root {
    Path(String),
    /// `uri` ends before `/document/`. `document` is the tree's own id.
    Tree {
        uri: String,
        document: Option<String>,
    },
}

impl Root {
    fn new(root: &str) -> Self {
        let canonical = roots::canonicalize(root);
        if roots::kind(&canonical) == roots::Kind::FilesystemPath {
            return Self::Path(canonical);
        }
        Self::Tree {
            document: tree_document(&canonical),
            uri: canonical,
        }
    }

    /// The way from the root down to `file`, or None when it isn't under it.
    fn path_to(&self, file: &str) -> Option<String> {
        match self {
            Self::Path(root) => {
                let path = roots::normalize_path(file);
                let rest = path.strip_prefix(root.as_str())?;
                (root.ends_with('/') || rest.starts_with('/')).then(|| rest.to_owned())
            }
            Self::Tree { uri, document } => {
                let encoded = file
                    .strip_prefix(uri.as_str())?
                    .strip_prefix("/document/")?;
                let Some(id) = roots::decode_component(encoded) else {
                    return Some(encoded.to_owned());
                };
                // Only storage Android names by its path has folders in its
                // ids. Anything else is listed flat, at the top.
                let below = document.as_deref().and_then(|tree| {
                    let rest = id.strip_prefix(tree)?;
                    (tree.ends_with(':') || rest.starts_with('/')).then(|| rest.to_owned())
                });
                Some(below.unwrap_or_else(|| id.replace('/', "_")))
            }
        }
    }
}

/// The document id of a SAF tree (`primary:Music`).
fn tree_document(uri: &str) -> Option<String> {
    let (_, tree) = uri.split_once("/tree/")?;
    roots::decode_component(tree.split('/').next()?)
}

fn split_cue(uri: &str) -> (&str, u32) {
    match uri.rsplit_once(CUE) {
        Some((file, sheet)) => {
            let track = sheet.rsplit_once(':').and_then(|(_, n)| n.parse().ok());
            (file, track.unwrap_or(0))
        }
        None => (uri, 0),
    }
}

/// Runs of digits by their number, the rest without regard to case, then the
/// name itself so that the order never depends on the library's.
type SortKey = (Vec<(String, u64)>, String);

fn sort_key(name: &str) -> SortKey {
    let mut parts: Vec<(String, u64)> = Vec::new();
    let mut text = String::new();
    let mut digits = String::new();
    for c in name.chars() {
        if c.is_ascii_digit() {
            digits.push(c);
            continue;
        }
        if !digits.is_empty() {
            parts.push((std::mem::take(&mut text), number(&digits)));
            digits.clear();
        }
        text.extend(c.to_lowercase());
    }
    parts.push((text, number(&digits)));
    (parts, name.to_owned())
}

fn number(digits: &str) -> u64 {
    if digits.is_empty() {
        0
    } else {
        digits.parse().unwrap_or(u64::MAX)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TREE: &str = "content://com.android.externalstorage.documents/tree/primary%3AMusic";

    fn uris(list: &[&str]) -> Vec<String> {
        list.iter().map(|uri| (*uri).to_owned()).collect()
    }

    fn names(level: &Level) -> Vec<&str> {
        level.folders.iter().map(|f| f.name.as_str()).collect()
    }

    #[test]
    fn walks_down_a_folder_as_it_is_on_the_disk() {
        let songs = uris(&[
            "/music/loose.mp3",
            "/music/Artist 10/a.flac",
            "/music/Artist 2/Album/CD1/10 - b.flac",
            "/music/Artist 2/Album/CD1/2 - a.flac",
            "/music/Artist 2/Album/CD1/1 - z.flac",
            "/musicals/no.mp3",
            "jellyfin:1",
            "content://media/external/audio/media/3",
        ]);
        let top = open("/music", &songs);
        assert_eq!(names(&top), ["Artist 2", "Artist 10"]);
        assert_eq!(top.songs, [0]);

        let artist = open(&top.folders[0].id, &songs);
        assert_eq!(names(&artist), ["Album"]);
        let album = open(&artist.folders[0].id, &songs);
        let disc = open(&album.folders[0].id, &songs);
        assert!(disc.folders.is_empty());
        assert_eq!(disc.songs, [4, 3, 2], "1, 2, 10");
    }

    #[test]
    fn a_root_reads_the_same_however_it_was_written() {
        let songs = uris(&["/music/A/a.mp3"]);
        for root in ["/music", "/music/", "/x/../music", "//music"] {
            assert_eq!(names(&open(root, &songs)), ["A"], "{root}");
        }
        assert_eq!(names(&open("/", &songs)), ["music"]);
        assert_eq!(names(&open("music", &uris(&["music/A/a.mp3"]))), ["A"]);
    }

    #[test]
    fn folders_that_start_alike_stay_apart() {
        let songs = uris(&["/m/Live/a.mp3", "/m/Live at Home/b.mp3", "/m/live/c.mp3"]);
        let top = open("/m", &songs);
        assert_eq!(names(&top), ["Live", "live", "Live at Home"]);
        assert_eq!(open(&top.folders[0].id, &songs).songs, [0]);
        assert_eq!(open(&top.folders[1].id, &songs).songs, [2]);
    }

    #[test]
    fn the_tracks_of_a_cue_sheet_follow_their_numbers() {
        let songs = uris(&[
            "/m/A/live.flac#linthra-cue=%2Fm%2FA%2Fa.cue:10",
            "/m/A/live.flac#linthra-cue=%2Fm%2FA%2Fa.cue:2",
            "/m/A/#1 hit.flac",
        ]);
        assert_eq!(open("/m\0A", &songs).songs, [2, 1, 0]);
    }

    #[test]
    fn walks_down_an_android_folder() {
        let songs = uris(&[
            &format!("{TREE}/document/primary%3AMusic%2FJazz%20%26%20co%2F01.mp3"),
            &format!("{TREE}/document/primary%3AMusic%2Floose.mp3"),
            &format!("{TREE}al/document/primary%3AMusical%2Fno.mp3"),
        ]);
        let top = open(TREE, &songs);
        assert_eq!(names(&top), ["Jazz & co"]);
        assert_eq!(top.songs, [1]);
        assert_eq!(open(&top.folders[0].id, &songs).songs, [0]);
    }

    #[test]
    fn a_whole_storage_and_one_without_paths() {
        let card = "content://com.android.externalstorage.documents/tree/1A2B-3C4D%3A";
        let songs = uris(&[&format!("{card}/document/1A2B-3C4D%3AA%2Fa.mp3")]);
        assert_eq!(names(&open(card, &songs)), ["A"]);

        let cloud = "content://com.example.cloud/tree/root";
        let songs = uris(&[
            &format!("{cloud}/document/msf%3A12"),
            &format!("{cloud}/document/a%2Fb"),
            &format!("{cloud}/document/%zz"),
        ]);
        let top = open(cloud, &songs);
        assert!(top.folders.is_empty());
        assert_eq!(top.songs.len(), 3, "nothing is lost");
    }

    #[test]
    fn a_music_folder_is_called_by_its_last_part() {
        assert_eq!(name("/home/me/Music/"), "Music");
        assert_eq!(name("/"), "/");
        assert_eq!(name(TREE), "Music");
        assert_eq!(
            name("content://com.android.externalstorage.documents/tree/primary%3A"),
            "primary"
        );
    }

    /// Whatever the library holds, each song under the root is found exactly
    /// once by walking all of it.
    #[test]
    fn walking_all_of_it_finds_every_song_once() {
        let mut random = 7u64;
        let mut next = |below: u64| {
            random = random
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            (random >> 33) % below
        };
        for _ in 0..200 {
            let parts = ["a", "A", "a b", "1", "01", "#x", "é", "...", "a%2Fb"];
            let songs: Vec<String> = (0..next(40))
                .map(|i| {
                    let mut path = "/r".to_owned();
                    for _ in 0..next(5) {
                        path.push('/');
                        path.push_str(parts[next(parts.len() as u64) as usize]);
                    }
                    format!("{path}/{i}.mp3")
                })
                .collect();
            let mut found = Vec::new();
            let mut open_next = vec!["/r".to_owned()];
            while let Some(folder) = open_next.pop() {
                let level = open(&folder, &songs);
                assert!(folder == "/r" || !(level.folders.is_empty() && level.songs.is_empty()));
                found.extend(level.songs);
                open_next.extend(level.folders.into_iter().map(|f| f.id));
            }
            found.sort_unstable();
            assert_eq!(found, (0..songs.len() as u32).collect::<Vec<_>>());
        }
    }
}
