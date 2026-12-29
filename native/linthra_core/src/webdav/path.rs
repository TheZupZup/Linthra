//! Where a file is on a WebDAV server, spelled one way.
//!
//! Servers escape the same path differently (`(` or `%28`, `%c3` or `%C3`),
//! and some hold names that aren't UTF-8. So a path is kept as its bytes,
//! percent-encoded: every byte but the unreserved ones is escaped, whatever
//! the server wrote. Two spellings of one path are then equal, and any name a
//! server lists can be asked for again.
//!
//! Case is kept: a server on a case-sensitive disk has two files where
//! another has one, and only the server knows.

use crate::url::{hex_value, is_unreserved, push_escaped};

/// A path below some folder of a server, without slashes around it. The
/// folder itself is the empty path.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct DavPath(String);

impl DavPath {
    /// Reads a path as a URL writes it. None when it climbs (`..`): nothing
    /// Linthra asks for lies outside the folder it was given.
    pub fn parse(encoded: &str) -> Option<Self> {
        let mut path = String::with_capacity(encoded.len());
        for segment in encoded.split('/') {
            let bytes = decode(segment);
            match bytes.as_slice() {
                b"" | b"." => continue,
                b".." => return None,
                _ => {}
            }
            if !path.is_empty() {
                path.push('/');
            }
            for b in bytes {
                if is_unreserved(b) {
                    path.push(char::from(b));
                } else {
                    push_escaped(&mut path, b);
                }
            }
        }
        Some(DavPath(path))
    }

    /// The path, encoded, as a URL takes it.
    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn is_root(&self) -> bool {
        self.0.is_empty()
    }

    /// How many folders deep it is: 0 for the root.
    pub fn depth(&self) -> usize {
        self.segments().count()
    }

    fn segments(&self) -> impl Iterator<Item = &str> {
        self.0.split('/').filter(|s| !s.is_empty())
    }

    /// The last part of the path as a person reads it, empty for the root. A
    /// byte that isn't UTF-8 shows as `\u{fffd}`.
    pub fn name(&self) -> String {
        let last = self.segments().last().unwrap_or_default();
        String::from_utf8_lossy(&decode(last)).into_owned()
    }

    /// The parts of the path as a person reads them, folders first.
    pub fn names(&self) -> Vec<String> {
        self.segments()
            .map(|s| String::from_utf8_lossy(&decode(s)).into_owned())
            .collect()
    }

    /// The whole path as a person reads it.
    pub fn label(&self) -> String {
        let names: Vec<Vec<u8>> = self.segments().map(decode).collect();
        String::from_utf8_lossy(&names.join(&b'/')).into_owned()
    }

    /// The folder it is in. The root is in itself.
    pub fn parent(&self) -> DavPath {
        DavPath(match self.0.rsplit_once('/') {
            Some((parent, _)) => parent.to_owned(),
            None => String::new(),
        })
    }

    /// `below`, which is relative to this path, from where this path starts.
    pub fn join(&self, below: &DavPath) -> DavPath {
        match (self.is_root(), below.is_root()) {
            (true, _) => below.clone(),
            (_, true) => self.clone(),
            _ => DavPath(format!("{}/{}", self.0, below.0)),
        }
    }

    /// What is left of this path below `folder`, None when it isn't in it.
    pub fn below(&self, folder: &DavPath) -> Option<DavPath> {
        if folder.is_root() {
            return Some(self.clone());
        }
        let rest = self.0.strip_prefix(&folder.0)?;
        if rest.is_empty() {
            return Some(DavPath::default());
        }
        rest.strip_prefix('/').map(|rest| DavPath(rest.to_owned()))
    }
}

/// The bytes `segment` stands for. A `%` that starts no escape is itself: a
/// server that forgot to escape `100%` still means that file. A `+` is a plus,
/// never a space.
fn decode(segment: &str) -> Vec<u8> {
    let bytes = segment.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut at = 0;
    while let Some(&b) = bytes.get(at) {
        match (b, bytes.get(at + 1), bytes.get(at + 2)) {
            (b'%', Some(h), Some(l)) if h.is_ascii_hexdigit() && l.is_ascii_hexdigit() => {
                out.push(hex_value(*h) << 4 | hex_value(*l));
                at += 3;
            }
            _ => {
                out.push(b);
                at += 1;
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn path(encoded: &str) -> DavPath {
        DavPath::parse(encoded).expect("a path")
    }

    #[test]
    fn one_path_has_one_spelling() {
        let expected = "Bon%20Iver/For%20Emma/01%20Flume%20%28live%29.flac";
        for spelling in [
            "/Bon%20Iver/For%20Emma/01%20Flume%20(live).flac",
            "Bon Iver/For Emma/01 Flume (live).flac",
            "//Bon%20Iver/./For%20Emma//01%20Flume%20%28live%29%2eflac/",
        ] {
            assert_eq!(path(spelling).as_str(), expected, "{spelling}");
        }
        assert_eq!(path("Bj%c3%b6rk"), path("Björk"));
    }

    #[test]
    fn names_that_break_urls_survive_the_trip() {
        for name in [
            "100%.mp3",
            "a+b.mp3",
            "#1.mp3",
            "what?.mp3",
            "a&b;c=d.mp3",
            "[x] 'y' \"z\".mp3",
            "%41.mp3",
            "音楽.flac",
            "Ленинград.ogg",
            "a\\b.mp3",
            "~x_-.mp3",
        ] {
            let mut encoded = String::new();
            for b in name.bytes() {
                push_escaped(&mut encoded, b);
            }
            let read = path(&encoded);
            assert_eq!(read.name(), name);
            assert_eq!(path(read.as_str()), read);
            assert!(!read.as_str().contains(['?', '#', '+', ' ']), "{read:?}");
        }
    }

    #[test]
    fn an_escaped_slash_never_becomes_a_folder() {
        assert_eq!(path("AC%2FDC/x.mp3").as_str(), "AC%2FDC/x.mp3");
        assert_eq!(path("AC%2FDC/x.mp3").depth(), 2);
        // Nor a way out of the folder.
        assert_eq!(path("..%2F..%2Fetc").depth(), 1);
    }

    #[test]
    fn a_path_never_climbs() {
        for climbing in ["..", "a/../b", "a/%2e%2e/b", "/%2E."] {
            assert_eq!(DavPath::parse(climbing), None, "{climbing}");
        }
        assert!(DavPath::parse("a/..b/...").is_some());
    }

    #[test]
    fn a_name_that_is_not_utf8_can_be_asked_for_again() {
        let latin1 = path("caf%E9.mp3");
        assert_eq!(latin1.as_str(), "caf%E9.mp3");
        assert_eq!(latin1.name(), "caf\u{fffd}.mp3");
        assert_eq!(path("Bj%C3%B6rk/caf%E9").label(), "Björk/caf\u{fffd}");
        assert_ne!(latin1, path("caf%C3%A9.mp3"));
    }

    #[test]
    fn case_is_kept() {
        assert_ne!(path("Song.mp3"), path("song.mp3"));
    }

    #[test]
    fn below_and_join_undo_each_other() {
        let folder = path("dav/Music");
        let song = path("dav/Music/A/b.mp3");
        let below = song.below(&folder).expect("in the folder");
        assert_eq!(below.as_str(), "A/b.mp3");
        assert_eq!(folder.join(&below), song);
        assert_eq!(folder.below(&folder), Some(DavPath::default()));
        // A name that only starts the same is another folder.
        assert_eq!(path("dav/Music2/x").below(&folder), None);
        assert_eq!(song.below(&DavPath::default()), Some(song.clone()));
        assert_eq!(path("a").parent(), DavPath::default());
        assert_eq!(song.parent().as_str(), "dav/Music/A");
    }
}
