//! The artwork disk cache (`ArtworkDiskCache`, lib/core/services/): which
//! bytes are an image, the covers on disk, writing one so a crash can't
//! leave half of it, and which to delete when the cache outgrows its limit
//! (test/fixtures/artwork_sniff_cases.txt, artwork_trim_cases.txt).
//!
//! Dart keeps what is in flight (a cover being fetched again, one just
//! handed to an image): it walks the trim plan and skips those.

use std::fs;
use std::io::{self, Write};
use std::path::Path;
use std::time::SystemTime;

/// Whether `bytes` start like an image a cover can be. An error page or a
/// JSON body sent with a 200 is not.
pub fn looks_like_image(bytes: &[u8]) -> bool {
    image_type(bytes).is_some()
}

/// Which kind of image a cover can be `bytes` start like, None for anything
/// else.
pub fn image_type(bytes: &[u8]) -> Option<&'static str> {
    match bytes {
        [0xFF, 0xD8, 0xFF, ..] => Some("image/jpeg"),
        [0x89, b'P', b'N', b'G', ..] => Some("image/png"),
        [b'G', b'I', b'F', b'8', ..] => Some("image/gif"),
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => Some("image/webp"),
        [b'B', b'M', ..] => Some("image/bmp"),
        _ => None,
    }
}

/// A cover on disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Cover {
    pub name: String,
    pub size: u64,
    pub modified: SystemTime,
}

/// The covers in `dir`: its `.img` files (a link to one counts), in the
/// order the folder lists them. None when there is no folder.
pub fn covers(dir: &Path) -> io::Result<Vec<Cover>> {
    let mut out = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if !name.ends_with(".img") {
            continue;
        }
        let meta = fs::metadata(entry.path())?;
        if !meta.is_file() {
            continue;
        }
        out.push(Cover {
            name,
            size: meta.len(),
            modified: meta.modified()?,
        });
    }
    Ok(out)
}

/// What a trim does: none when the covers fit under `max_bytes`; else the
/// covers to delete in order (the least recently written first), their
/// total size, and the size to bring it down to, a tenth under the limit so
/// the next few writes don't trim again.
pub fn plan_trim(covers: &[Cover], max_bytes: i64) -> Option<(Vec<usize>, i64, i64)> {
    let total = covers.iter().fold(0i64, |sum, c| {
        sum.saturating_add(i64::try_from(c.size).unwrap_or(i64::MAX))
    });
    if total <= max_bytes {
        return None;
    }
    let mut order: Vec<usize> = (0..covers.len()).collect();
    order.sort_by_key(|&i| covers[i].modified);
    Some((order, total, max_bytes - max_bytes / 10))
}

/// Writes `bytes` as `name` in `dir`, by way of a temp file renamed over
/// it, so a crash mid-write can't leave a cover cut short that would fail
/// to decode until trimmed.
pub fn write_cover(dir: &Path, name: &str, bytes: &[u8]) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let file = dir.join(name);
    let tmp = dir.join(format!("{name}.tmp"));
    let mut out = fs::File::create(&tmp)?;
    out.write_all(bytes)?;
    out.sync_all()?;
    drop(out);
    fs::rename(&tmp, &file)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn images_are_told_by_their_first_bytes() {
        assert!(looks_like_image(&[0xFF, 0xD8, 0xFF, 0]));
        assert!(looks_like_image(b"RIFF\0\0\0\0WEBPVP8"));
        assert!(!looks_like_image(b"RIFF\0\0\0\0WAVE"));
        assert!(!looks_like_image(b"<html>"));
        assert!(!looks_like_image(&[0xFF, 0xD8]));
        assert!(looks_like_image(b"BM"));
    }

    #[test]
    fn the_oldest_go_first_down_to_a_tenth_under_the_limit() {
        let at = |s| SystemTime::UNIX_EPOCH + Duration::from_secs(s);
        let covers = vec![
            Cover {
                name: "a.img".into(),
                size: 50,
                modified: at(3),
            },
            Cover {
                name: "b.img".into(),
                size: 50,
                modified: at(1),
            },
            Cover {
                name: "c.img".into(),
                size: 50,
                modified: at(2),
            },
        ];
        assert_eq!(plan_trim(&covers, 150), None);
        assert_eq!(plan_trim(&covers, 100), Some((vec![1, 2, 0], 150, 90)));
    }
}
