//! How a download that was cut off goes on (`fetchDownload` and
//! `CacheDownloadRepository` in Dart): whether the rest of a file can be
//! asked for, what the server's answer to that means, and when to try.
//!
//! The rest is only joined to what is on disk when the server says it is the
//! same file (RFC 9110, `If-Range`): a song that was tagged again meanwhile
//! would otherwise be saved half old, half new.

/// How long to wait before each try in a row that brought nothing. After
/// the last one the download fails.
const WAITS_MS: [u32; 4] = [1_000, 5_000, 20_000, 60_000];

/// A connection that brought this much was good, and the tries start over.
/// One that drops every few bytes doesn't get to try forever.
const GOOD_BYTES: i64 = 256 * 1024;

/// What an answer says about the file it carries.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Head {
    pub status: u16,
    pub etag: Option<String>,
    pub last_modified: Option<String>,
    pub content_range: Option<String>,
    pub content_encoding: Option<String>,
}

impl Head {
    /// A compressed body's bytes aren't the file's, so they can't be counted
    /// into it.
    fn encoded(&self) -> bool {
        self.content_encoding
            .as_deref()
            .is_some_and(|e| !e.trim().is_empty() && !e.trim().eq_ignore_ascii_case("identity"))
    }

    /// What names this version of the file: its ETag, unless it is a weak
    /// one (which two different files may share), else its date. None when
    /// the rest of it can't be asked for.
    pub fn version(&self) -> Option<&str> {
        if self.encoded() {
            return None;
        }
        self.etag
            .as_deref()
            .map(str::trim)
            .filter(|etag| etag.starts_with('"'))
            .or_else(|| self.last_modified.as_deref().map(str::trim))
            .filter(|version| !version.is_empty())
    }
}

/// What came back when the rest of a file was asked for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Rest {
    /// The rest of the same file.
    Rest,
    /// The whole file, from its start.
    Whole,
    /// Neither: the whole file has to be asked for.
    AskWhole,
    /// Nothing now, maybe later.
    Later,
    /// Nothing, and asking again won't change that.
    Refused,
}

/// What `head` means when the file from byte `from` was asked for, of the
/// `version` whose first answer announced `total` bytes.
pub fn rest(head: &Head, from: i64, total: Option<i64>, version: &str) -> Rest {
    match head.status {
        206 => {
            let same = head.version().is_none_or(|now| {
                // Only an answer with the same kind of mark can differ.
                now == version || now.starts_with('"') != version.starts_with('"')
            });
            let range = head.content_range.as_deref().and_then(range);
            match range {
                Some((start, size))
                    if start == from
                        && same
                        && !head.encoded()
                        && (size.is_none() || total.is_none() || size == total) =>
                {
                    Rest::Rest
                }
                _ => Rest::AskWhole,
            }
        }
        200..=299 => Rest::Whole,
        416 => Rest::AskWhole,
        408 | 425 | 429 | 500..=599 => Rest::Later,
        _ => Rest::Refused,
    }
}

/// The first byte and the file's size in `bytes 5-9/10`. The size is none
/// when the server doesn't know it (`*`).
fn range(header: &str) -> Option<(i64, Option<i64>)> {
    let unit = header.trim();
    let (name, rest) = unit.split_once(' ')?;
    if !name.eq_ignore_ascii_case("bytes") {
        return None;
    }
    let (range, size) = rest.split_once('/')?;
    let (start, _) = range.split_once('-')?;
    let size = match size.trim() {
        "*" => None,
        size => Some(size.parse().ok()?),
    };
    Some((start.trim().parse().ok()?, size))
}

/// The next try after `tries` in a row, the last of which brought `gained`
/// bytes: how many that makes, and how long to wait for it. None when the
/// download has failed.
pub fn next_try(tries: u32, gained: i64) -> Option<(u32, u32)> {
    let tries = if gained >= GOOD_BYTES { 0 } else { tries };
    let wait = WAITS_MS.get(tries as usize)?;
    Some((tries + 1, *wait))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn head(status: u16) -> Head {
        Head {
            status,
            ..Head::default()
        }
    }

    fn part(range: &str) -> Head {
        Head {
            content_range: Some(range.to_owned()),
            etag: Some("\"a\"".to_owned()),
            ..head(206)
        }
    }

    #[test]
    fn a_file_is_named_by_a_strong_etag_or_its_date() {
        let date = "Mon, 28 Dec 2026 10:00:00 GMT";
        let both = Head {
            etag: Some("\"a\"".to_owned()),
            last_modified: Some(date.to_owned()),
            ..head(200)
        };
        assert_eq!(both.version(), Some("\"a\""));
        let weak = Head {
            etag: Some("W/\"a\"".to_owned()),
            ..both.clone()
        };
        assert_eq!(weak.version(), Some(date));
        let compressed = Head {
            content_encoding: Some("gzip".to_owned()),
            ..both
        };
        assert_eq!(compressed.version(), None);
        assert_eq!(head(200).version(), None);
    }

    #[test]
    fn only_the_rest_of_the_same_file_is_joined() {
        let is = |head: &Head| rest(head, 5, Some(10), "\"a\"");
        assert_eq!(is(&part("bytes 5-9/10")), Rest::Rest);
        assert_eq!(is(&part("bytes 5-9/*")), Rest::Rest);
        for wrong in [
            "bytes 4-9/10",
            "bytes 5-9/11",
            "bytes */10",
            "items 5-9/10",
            "bytes 5",
            "",
        ] {
            assert_eq!(is(&part(wrong)), Rest::AskWhole, "{wrong}");
        }
        // A server that ignores If-Range still says it is another file.
        let changed = Head {
            etag: Some("\"b\"".to_owned()),
            ..part("bytes 5-9/10")
        };
        assert_eq!(is(&changed), Rest::AskWhole);
        assert_eq!(is(&head(206)), Rest::AskWhole);
    }

    #[test]
    fn other_answers_say_whether_to_ask_again() {
        let is = |status| rest(&head(status), 5, Some(10), "\"a\"");
        assert_eq!(is(200), Rest::Whole);
        assert_eq!(is(416), Rest::AskWhole);
        assert_eq!(is(503), Rest::Later);
        assert_eq!(is(429), Rest::Later);
        assert_eq!(is(401), Rest::Refused);
        assert_eq!(is(404), Rest::Refused);
        assert_eq!(is(302), Rest::Refused);
    }

    #[test]
    fn tries_run_out_unless_one_brought_enough() {
        let mut tries = 0;
        let mut waits = Vec::new();
        while let Some((next, wait)) = next_try(tries, 10) {
            tries = next;
            waits.push(wait);
        }
        assert_eq!(waits, WAITS_MS);
        assert_eq!(next_try(tries, GOOD_BYTES), Some((1, WAITS_MS[0])));
    }
}
