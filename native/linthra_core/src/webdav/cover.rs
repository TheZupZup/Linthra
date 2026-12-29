//! Which cover a song on a WebDAV server has: the image in its folder, else
//! the picture in the file itself.

use super::multistatus::Resource;
use crate::hash::sha256_hex;

/// How a cover is called in the library. What follows is where it is below
/// the server's address, an image or a song, and which version of it: no
/// address, name or password.
pub const SCHEME: &str = "webdav-cover:";

const VERSION_LENGTH: usize = 8;

const IMAGES: [&str; 4] = ["jpg", "jpeg", "png", "webp"];

/// What a cover in its own file is called, the likeliest first.
const NAMES: [&str; 5] = ["cover", "folder", "front", "album", "albumart"];

/// Whether `name` is an image's.
pub fn is_image(name: &str) -> bool {
    name.rsplit_once('.')
        .is_some_and(|(_, extension)| IMAGES.contains(&extension.to_ascii_lowercase().as_str()))
}

/// Which of `files` is the cover of the songs next to it.
pub fn pick<'a>(files: impl Iterator<Item = &'a Resource>) -> Option<&'a Resource> {
    files
        .filter(|file| !file.is_folder && file.size != Some(0))
        .filter_map(|file| {
            let name = file.path.name();
            Some((rank(&name)?, name, file))
        })
        .min_by(|a, b| (a.0, &a.1).cmp(&(b.0, &b.1)))
        .map(|(_, _, file)| file)
}

/// Windows leaves `AlbumArt_{…}_Large.jpg` and a much smaller `…_Small.jpg`.
fn rank(name: &str) -> Option<usize> {
    if !is_image(name) {
        return None;
    }
    let name = name.to_ascii_lowercase();
    let (stem, _) = name.rsplit_once('.')?;
    match NAMES.iter().position(|known| *known == stem) {
        Some(at) => Some(at),
        None if !stem.starts_with("albumart") => None,
        None if stem.ends_with("small") => Some(NAMES.len() + 1),
        None => Some(NAMES.len()),
    }
}

/// Stands for a file as it is now, so a cover that was replaced is another.
pub fn version(size: Option<i64>, modified: Option<&str>, etag: Option<&str>) -> String {
    let mut version = sha256_hex(format!("{size:?} {modified:?} {etag:?}").as_bytes());
    version.truncate(VERSION_LENGTH);
    version
}

/// [version] of what a listing says of `file`.
pub fn version_of(file: &Resource) -> String {
    let size = file.size.and_then(|size| i64::try_from(size).ok());
    version(size, file.modified.as_deref(), file.etag.as_deref())
}

/// What a song keeps of its cover in the file at `path`.
pub fn reference(path: &str, version: &str) -> String {
    format!("{SCHEME}{path}#{version}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::webdav::path::DavPath;

    fn picked(names: &[&str]) -> Option<String> {
        let files: Vec<Resource> = names
            .iter()
            .map(|name| Resource {
                path: DavPath::parse(name).expect("a name"),
                ..Resource::default()
            })
            .collect();
        pick(files.iter()).map(|file| file.path.name())
    }

    #[test]
    fn the_likeliest_image_is_the_cover() {
        for (names, cover) in [
            (&["back.jpg", "Folder.JPG", "cover.png"][..], "cover.png"),
            (&["cover.jpg", "Cover.webp", "cover.txt"], "Cover.webp"),
            (&["AlbumArtSmall.jpg", "Folder.jpg"], "Folder.jpg"),
            (
                &["AlbumArtSmall.jpg", "AlbumArt_%7B1%7D_Large.jpg"],
                "AlbumArt_{1}_Large.jpg",
            ),
            (&["AlbumArtSmall.jpg", "booklet.jpg"], "AlbumArtSmall.jpg"),
        ] {
            assert_eq!(picked(names).as_deref(), Some(cover), "{names:?}");
        }
        assert_eq!(picked(&["back.jpg", "cover", "cover.flac", "me.png"]), None);
    }

    #[test]
    fn a_folder_or_an_empty_file_is_no_cover() {
        let mut file = Resource {
            path: DavPath::parse("cover.jpg").expect("a name"),
            is_folder: true,
            ..Resource::default()
        };
        assert_eq!(pick([&file].into_iter()), None);
        file.is_folder = false;
        file.size = Some(0);
        assert_eq!(pick([&file].into_iter()), None);
        file.size = Some(1);
        assert_eq!(pick([&file].into_iter()), Some(&file));
    }

    #[test]
    fn a_replaced_cover_is_another_one() {
        let one = version(Some(1), Some("Mon"), None);
        assert_eq!(one.len(), 8);
        assert_eq!(one, version(Some(1), Some("Mon"), None));
        for other in [
            version(Some(2), Some("Mon"), None),
            version(Some(1), Some("Tue"), None),
            version(Some(1), Some("Mon"), Some("\"a\"")),
        ] {
            assert_ne!(one, other);
        }
    }
}
