//! Replays test/fixtures/media_browser_cases.txt: what the Dart `MediaId`,
//! `MediaBrowseOptions` and `MediaBrowserTree` made of each id, window and
//! section size before the rules moved here.

use crate::hash::sha256_hex;
use crate::media_browser::{
    browse_page_of, leaf, listed_track_of, page_id, page_label, page_subtitle, page_title, plan,
    queue_row, window, LeafKind, Plan, Window,
};

const CASES: &str = include_str!("../../../test/fixtures/media_browser_cases.txt");

fn units(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn text(units: &[u16]) -> String {
    String::from_utf16(units).expect("text")
}

/// The song titles of the catalog the cases were recorded on.
fn title_of(i: usize) -> String {
    if i.is_multiple_of(13) {
        format!("Long long long title number {i} for testing")
    } else if i.is_multiple_of(17) {
        format!("\u{e9}{i}\u{e9}")
    } else {
        format!("Song {i}")
    }
}

fn opt(text: Option<&[u16]>) -> String {
    text.map_or_else(|| "-".to_string(), self::text)
}

fn number(field: &str) -> Option<i64> {
    (field != "-" && field != "null").then(|| field.parse().expect("number"))
}

/// The rows of a pages answer, as the app builds them.
fn page_rows(section: &str, pages: &[(usize, usize)]) -> Vec<String> {
    pages
        .iter()
        .map(|(from, to)| {
            let title = |i: usize| units(&title_of(i));
            format!(
                "{}|{}|{}",
                text(&page_id(&units(section), *from, *to)),
                text(&page_title(*from, *to)),
                text(&page_subtitle(&title(*from), &title(to - 1))),
            )
        })
        .collect()
}

#[test]
fn replays_every_shared_case() {
    let mut replayed = 0;
    for line in CASES.lines() {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.split('\t').collect();
        let case = format!("case {line:?}");
        match f[0] {
            "page" => {
                let got = browse_page_of(&units(f[1])).map_or_else(
                    || "null".to_string(),
                    |p| format!("{}|{}|{}", text(&p.section), p.start, p.end),
                );
                assert_eq!(got, f[2], "{case}");
            }
            "listed" => {
                let (id, hash) = listed_track_of(&units(f[1]));
                assert_eq!(
                    format!("{}|{}", text(&id), opt(hash.as_deref())),
                    f[2],
                    "{case}"
                );
            }
            "queue" => {
                let (index, hash) = queue_row(&units(f[1]));
                assert_eq!(format!("{index}|{}", opt(hash.as_deref())), f[2], "{case}");
            }
            kind @ ("album" | "artist" | "playlist") => {
                let kind = match kind {
                    "album" => LeafKind::Album,
                    "artist" => LeafKind::Artist,
                    _ => LeafKind::Playlist,
                };
                let (container, index) = leaf(kind, &units(f[1]));
                assert_eq!(format!("{}|{index}", text(&container)), f[2], "{case}");
            }
            kind @ ("favorite" | "offline") => {
                let kind = if kind == "favorite" {
                    LeafKind::Favorite
                } else {
                    LeafKind::Offline
                };
                assert_eq!(leaf(kind, &units(f[1])).1.to_string(), f[2], "{case}");
            }
            "window" => {
                let len: usize = f[1].parse().expect("len");
                let (page, size) = (number(f[2]).unwrap_or(-1), number(f[3]).unwrap_or(-1));
                let got = match window(len, page, size) {
                    Window::All => "all".to_string(),
                    Window::Empty => "empty".to_string(),
                    Window::Slice(from, to) => format!("{from}|{}", to - from),
                };
                assert_eq!(got, f[4], "{case}");
            }
            "plan" => {
                let n: usize = f[1].parse().expect("size");
                let (section, start, end) = match browse_page_of(&units(f[2])) {
                    Some(p) => (text(&p.section), p.start, p.end),
                    None => (f[2].to_string(), 0, i64::try_from(n).expect("size")),
                };
                let got = match plan(n, start, end) {
                    Plan::Empty => "empty".to_string(),
                    Plan::Leaves(from, to) => format!(
                        "leaves\t{}\t{}\t{}",
                        to - from,
                        title_of(from),
                        title_of(to - 1)
                    ),
                    Plan::Pages(pages) => {
                        let rows = page_rows(&section, &pages);
                        let digest = sha256_hex(
                            rows.iter()
                                .map(|r| format!("{}\n", r.replace('|', "\u{1}")))
                                .collect::<String>()
                                .as_bytes(),
                        );
                        format!(
                            "pages\t{}\t{}\t{}\t{digest}",
                            rows.len(),
                            rows[0],
                            rows[rows.len() - 1]
                        )
                    }
                };
                assert_eq!(got, f[3..].join("\t"), "{case}");
            }
            "label" => {
                assert_eq!(text(&page_label(&units(f[1]))), f[2], "{case}");
            }
            other => panic!("unknown case kind {other:?}"),
        }
        replayed += 1;
    }
    assert!(replayed >= 1200, "only {replayed} cases");
}
