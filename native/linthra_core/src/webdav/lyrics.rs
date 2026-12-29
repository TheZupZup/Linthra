//! The lyrics next to a song on a WebDAV server: `Song.lrc` or `Song.txt`
//! beside `Song.flac`, as for a song on this device.

use std::io::Read;

use super::client::{NoFile, Problem};
use super::path::DavPath;
use super::tag_reader::Files;

/// The longest text read. The lyrics of a song are a few thousand bytes, and
/// a `.txt` may be anything.
const LONGEST: u64 = 1 << 20;

/// What the file next to `song` that ends in `extension` says. None when there
/// is none.
pub fn read(
    server: &impl Files,
    song: &DavPath,
    extension: &str,
) -> Result<Option<String>, Problem> {
    let Some(path) = beside(song, extension) else {
        return Ok(None);
    };
    let file = match server.read_file(&path, 0, None) {
        Ok(file) => file,
        // Some servers show a page of their own for a file they don't have.
        Err(NoFile::PastTheEnd(_) | NoFile::Problem(Problem::Missing | Problem::NotWebdav)) => {
            return Ok(None)
        }
        Err(NoFile::Problem(problem)) => return Err(problem),
    };
    let mut text = Vec::new();
    let read = file.body.take(LONGEST + 1).read_to_end(&mut text);
    let length = text.len() as u64;
    if length > LONGEST {
        return Ok(None);
    }
    if read.is_err() || file.size.is_some_and(|size| length < size) {
        return Err(Problem::Unreachable);
    }
    // One stray byte loses no more than itself.
    Ok(Some(String::from_utf8_lossy(&text).into_owned()))
}

fn beside(song: &DavPath, extension: &str) -> Option<DavPath> {
    let whole = song.as_str();
    let name = whole.rfind('/').map_or(0, |slash| slash + 1);
    let dot = whole[name..].rfind('.').filter(|dot| *dot > 0);
    let stem = dot.map_or(whole, |dot| &whole[..name + dot]);
    DavPath::parse(&format!("{stem}.{extension}")).filter(|path| path != song)
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::*;
    use crate::webdav::client::File;

    struct Shelf {
        answer: Result<Vec<u8>, NoFile>,
        size: Option<u64>,
    }

    impl Files for Shelf {
        fn read_file(&self, path: &DavPath, _: u64, _: Option<u64>) -> Result<File, NoFile> {
            assert_eq!(path.as_str(), "A/01%20Song.lrc");
            let bytes = self.answer.clone()?;
            Ok(File {
                body: Box::new(Cursor::new(bytes)),
                size: self.size,
                etag: None,
                modified: None,
                content_type: None,
                is_part: false,
            })
        }
    }

    fn lyrics(
        answer: Result<Vec<u8>, NoFile>,
        size: Option<u64>,
    ) -> Result<Option<String>, Problem> {
        let song = DavPath::parse("A/01%20Song.flac").expect("a path");
        read(&Shelf { answer, size }, &song, "lrc")
    }

    #[test]
    fn lyrics_are_read_whole_or_not_at_all() {
        let text = Ok(Some("[00:01]la".to_owned()));
        assert_eq!(lyrics(Ok(b"[00:01]la".to_vec()), Some(9)), text);
        assert_eq!(lyrics(Ok(b"[00:01]la".to_vec()), None), text);
        let cut = lyrics(Ok(b"[00:01]la".to_vec()), Some(10));
        assert_eq!(cut, Err(Problem::Unreachable));
        let odd = lyrics(Ok(b"\xE9t\xC3\xA9".to_vec()), None);
        assert_eq!(odd, Ok(Some("\u{FFFD}t\u{E9}".to_owned())));
        // Whatever that is, nobody sings it.
        let long = vec![b'a'; LONGEST as usize + 1];
        assert_eq!(lyrics(Ok(long), None), Ok(None));
    }

    #[test]
    fn no_lyrics_are_told_from_a_server_that_fails() {
        for none in [
            NoFile::PastTheEnd(Some(0)),
            Problem::Missing.into(),
            Problem::NotWebdav.into(),
        ] {
            assert_eq!(lyrics(Err(none), None), Ok(None));
        }
        for problem in [Problem::Unreachable, Problem::LoginRefused] {
            assert_eq!(lyrics(Err(problem.clone().into()), None), Err(problem));
        }
    }

    #[test]
    fn lyrics_are_called_like_their_song() {
        for (song, lyrics) in [
            ("a.b/c.d.mp3", Some("a.b/c.d.lrc")),
            ("a.b/song", Some("a.b/song.lrc")),
            ("a/.mp3", Some("a/.mp3.lrc")),
            ("song.lrc", None),
        ] {
            let path = beside(&DavPath::parse(song).expect("a path"), "lrc");
            assert_eq!(path.as_ref().map(DavPath::as_str), lyrics, "{song}");
        }
    }
}
