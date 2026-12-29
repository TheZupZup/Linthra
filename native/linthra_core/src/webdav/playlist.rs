//! Playlist files on a WebDAV server, `.m3u` and `.m3u8`: which songs of the
//! library they list. They are only read.
//!
//! Whatever wrote one saw the music from where it ran: a player on the NAS
//! writes `/volume1/music/A/x.mp3`, a PC `M:\A\x.mp3`, and what sits next to
//! the music `../A/x.mp3`, or `A/x.mp3` from the top of the music folder. The
//! first two aren't where the server has the song, so those are looked for by
//! the end of their path.

use std::io::Read;

use super::client::{NoFile, Problem};
use super::multistatus::Listing;
use super::path::DavPath;
use super::song::SCHEME;
use super::tag_reader::Files;
use crate::library_grouping::fold;

/// The longest file read: some 40,000 songs.
const LONGEST: u64 = 4 << 20;

#[derive(Debug, PartialEq, Eq)]
pub struct Playlist {
    pub name: String,
    /// Uris of the library, in its order.
    pub songs: Vec<String>,
    /// How many of its entries the library doesn't have.
    pub missing: usize,
}

pub fn is_playlist(name: &str) -> bool {
    name.rsplit_once('.')
        .is_some_and(|(_, end)| ["m3u", "m3u8"].contains(&end.to_ascii_lowercase().as_str()))
}

/// The playlist files directly in the folder that was listed, by name.
pub fn in_folder(listing: &Listing) -> Vec<&DavPath> {
    let mut files: Vec<&DavPath> = listing
        .children
        .iter()
        .filter(|file| !file.is_folder && is_playlist(&file.path.name()))
        .map(|file| &file.path)
        .collect();
    files.sort_by_cached_key(|path| path.name().to_lowercase());
    files
}

/// What the file at `path` says.
pub fn fetch(server: &impl Files, path: &DavPath) -> Result<String, Problem> {
    let file = match server.read_file(path, 0, None) {
        Ok(file) => file,
        Err(NoFile::PastTheEnd(_)) => return Ok(String::new()),
        Err(NoFile::Problem(problem)) => return Err(problem),
    };
    let mut text = Vec::new();
    let read = file.body.take(LONGEST + 1).read_to_end(&mut text);
    let length = text.len() as u64;
    if length > LONGEST {
        return Err(Problem::BadAnswer);
    }
    if read.is_err() || file.size.is_some_and(|size| length < size) {
        return Err(Problem::Unreachable);
    }
    Ok(decoded(text))
}

/// `.m3u8` is UTF-8. `.m3u` is that too by now, or else what Windows wrote.
fn decoded(text: Vec<u8>) -> String {
    match String::from_utf8(text) {
        Ok(text) => text.trim_start_matches('\u{feff}').to_owned(),
        Err(error) => error.into_bytes().into_iter().map(char::from).collect(),
    }
}

/// The songs that the playlist at `path`, which says `text`, lists out of
/// `library`, uris of this server. `root` is the music folder, and `address`
/// where the server is.
pub fn read(
    path: &DavPath,
    text: &str,
    library: &[String],
    root: &DavPath,
    address: &str,
) -> Playlist {
    let host = address
        .split_once("://")
        .map_or("", |(_, rest)| host_and_path(rest).0);
    let library = Library::new(library, root);
    let folders = [path.parent().names(), root.names()];
    let mut playlist = Playlist {
        name: titled(path),
        songs: Vec::new(),
        missing: 0,
    };
    for line in text.lines().map(str::trim) {
        if let Some(name) = line.strip_prefix("#PLAYLIST:").map(str::trim) {
            if !name.is_empty() {
                playlist.name = name.to_owned();
            }
        }
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        match spellings(line, &folders, host)
            .iter()
            .find_map(|e| library.find(e))
        {
            Some(song) => playlist.songs.push(song.to_owned()),
            None => playlist.missing += 1,
        }
    }
    playlist
}

/// What the file is called, without its ending.
fn titled(path: &DavPath) -> String {
    let name = path.name();
    name.rsplit_once('.')
        .map_or(name.as_str(), |(stem, _)| stem)
        .to_owned()
}

/// The two in an address without its `http://`.
fn host_and_path(rest: &str) -> (&str, &str) {
    let (at, path) = rest.split_once('/').unwrap_or((rest, ""));
    let at = at.rsplit_once('@').map_or(at, |(_, at)| at);
    (at.rsplit_once(':').map_or(at, |(host, _)| host), path)
}

/// Where an entry says its song is.
#[derive(Debug, PartialEq, Eq)]
enum Entry {
    /// On the server.
    Here(Vec<String>),
    /// From somewhere on the machine that wrote it.
    Elsewhere(Vec<String>),
}

/// The ways to read `line`, the likeliest first, from one of `folders` if it
/// doesn't say where it starts. None for a song on the web.
fn spellings(line: &str, folders: &[Vec<String>], host: &str) -> Vec<Entry> {
    let mut absolute = false;
    let mut line = line;
    let mut is_url = false;
    if let Some((scheme, rest)) = line.split_once("://") {
        let (at, path) = host_and_path(rest);
        match scheme.to_ascii_lowercase().as_str() {
            "file" => {}
            "http" | "https" if at.eq_ignore_ascii_case(host) => {}
            _ => return Vec::new(),
        }
        (absolute, is_url, line) = (true, true, path);
    }
    let bytes = line.as_bytes();
    if bytes.len() > 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        (absolute, line) = (true, &line[2..]);
    }
    absolute |= line.starts_with(['/', '\\']);

    let mut texts = vec![line.to_owned()];
    if line.contains('%') {
        // Names with a real `%` in them are rarer in an address than out of
        // one.
        let decoded = unescaped(line);
        texts.insert(if is_url { 0 } else { 1 }, decoded);
    }
    let mut entries = Vec::new();
    for text in &texts {
        // A `\` may be part of a name anywhere but on Windows.
        let separators: &[&[char]] = if text.contains('\\') {
            &[&['/'], &['/', '\\']]
        } else {
            &[&['/']]
        };
        for separators in separators {
            let parts = || text.split(*separators);
            if absolute {
                entries.push(Entry::Elsewhere(walked(Vec::new(), parts())));
            } else {
                let from = folders.iter().cloned();
                entries.extend(from.map(|folder| Entry::Here(walked(folder, parts()))));
            }
        }
    }
    entries
}

/// Where `parts` lead to from the folder `way`.
fn walked<'a>(mut way: Vec<String>, parts: impl Iterator<Item = &'a str>) -> Vec<String> {
    for part in parts {
        match part {
            "" | "." => {}
            ".." => {
                way.pop();
            }
            part => way.push(part.to_owned()),
        }
    }
    way
}

/// `text` with its `%20` as spaces, whatever it holds besides.
fn unescaped(text: &str) -> String {
    let parts: Vec<String> = text
        .split('/')
        .map(|part| match DavPath::parse(part) {
            Some(path) if !path.is_root() => path.name(),
            _ => part.to_owned(),
        })
        .collect();
    parts.join("/")
}

/// The songs of the library, sorted by their paths read backwards: those that
/// end alike are next to each other.
struct Library<'a>(Vec<Song<'a>>);

struct Song<'a> {
    /// File first, folded.
    folded: Vec<String>,
    names: Vec<String>,
    uri: &'a str,
    /// How deep it is below the music folder.
    depth: usize,
}

/// `names` backwards. Upper and lower case, and the two ways to write an
/// accent, differ between systems.
fn folded(names: &[String]) -> Vec<String> {
    let plain = |name: &String| {
        let lower = name.to_lowercase();
        let bare = lower
            .chars()
            .filter(|c| !('\u{300}'..='\u{36f}').contains(c));
        fold(&bare.collect::<String>())
    };
    names.iter().rev().map(plain).collect()
}

/// How many names at the start of both are the same.
fn shared<'a>(a: impl Iterator<Item = &'a String>, b: impl Iterator<Item = &'a String>) -> usize {
    a.zip(b).take_while(|(a, b)| a == b).count()
}

/// So many songs that end alike are nobody's `song.mp3` and `Song.mp3`.
const MOST_ALIKE: usize = 16;

impl<'a> Library<'a> {
    fn new(uris: &'a [String], root: &DavPath) -> Self {
        let song = |uri: &'a String| {
            let path = DavPath::parse(uri.strip_prefix(SCHEME)?)?;
            let names = path.names();
            Some(Song {
                folded: folded(&names),
                names,
                uri,
                depth: path.below(root).unwrap_or(path).depth(),
            })
        };
        let mut songs: Vec<Song> = uris.iter().filter_map(song).collect();
        songs.sort_unstable_by(|a, b| a.folded.cmp(&b.folded));
        Library(songs)
    }

    /// The song `entry` means, None unless only one can be meant.
    fn find(&self, entry: &Entry) -> Option<&'a str> {
        let (names, is_here) = match entry {
            Entry::Here(names) => (names, true),
            Entry::Elsewhere(names) => (names, false),
        };
        let wanted = folded(names);
        let same = |song: &Song| shared(song.folded.iter(), wanted.iter());
        let at = self.0.partition_point(|song| song.folded < wanted);
        let (before, after) = self.0.split_at(at);
        let most = before
            .last()
            .map_or(0, same)
            .max(after.first().map_or(0, same));
        let alike: Vec<&Song> = before
            .iter()
            .rev()
            .take_while(|song| same(song) == most)
            .chain(after.iter().take_while(|song| same(song) == most))
            .take(MOST_ALIKE)
            .collect();
        if most == 0 || alike.len() == MOST_ALIKE {
            return None;
        }
        let is_it = |song: &&&Song| {
            if is_here {
                return most == song.folded.len() && most == wanted.len();
            }
            // What is above the music folder has another name there, or the
            // entry starts from a folder in it. Any other difference is
            // another song.
            most >= 2 && (most >= song.depth || most == wanted.len())
        };
        let mut found: Vec<(usize, &str)> = alike
            .iter()
            .filter(is_it)
            .map(|song| {
                (
                    shared(song.names.iter().rev(), names.iter().rev()),
                    song.uri,
                )
            })
            .collect();
        found.sort_unstable();
        match found.as_slice() {
            [.., (next, _), (exact, _)] if next == exact => None,
            [.., (_, uri)] => Some(uri),
            [] => None,
        }
    }
}

#[cfg(test)]
#[path = "playlist_test.rs"]
mod tests;
