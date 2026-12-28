//! Replays test/fixtures/lyrics_text_cases.txt, the lines the Dart parser
//! read out of each text before reading moved here. Lines at the same time are compared as a set: Dart
//! sorted more than 32 lines with an unstable sort, which could swap them;
//! here they keep the file's order (see `lyrics`).

use crate::lyrics::{parse_lrc, parse_plain, Line};

type Read = Option<Vec<(String, Option<i64>)>>;
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/lyrics_text_cases.txt");

fn expected(value: Option<&Value>) -> Read {
    let Some(Value::Array(lines)) = value else {
        return None;
    };
    Some(
        lines
            .iter()
            .map(|line| {
                let Value::Array(pair) = line else {
                    panic!("a line is a pair")
                };
                let start_ms = match pair[1] {
                    Value::Int(ms) => Some(ms),
                    _ => None,
                };
                (pair[0].as_str().expect("text").to_string(), start_ms)
            })
            .collect(),
    )
}

fn read(lines: Option<Vec<Line>>, input: &str) -> Read {
    lines.map(|lines| {
        lines
            .iter()
            .map(|l| (l.text(input).to_string(), l.start_ms))
            .collect()
    })
}

/// `lines` with those at the same time in one order, whatever it was.
fn ties_sorted(lines: Read) -> Read {
    lines.map(|mut lines| {
        lines.sort_by(|a, b| (a.1, &a.0).cmp(&(b.1, &b.0)));
        lines
    })
}

#[test]
fn every_recorded_text_reads_the_same() {
    let mut count = 0;
    for case in CASES.lines() {
        let case = json::parse(case).expect("a JSON case");
        let text = case.get("text").and_then(Value::as_str).expect("text");
        assert_eq!(
            ties_sorted(read(parse_lrc(text), text)),
            ties_sorted(expected(case.get("lrc"))),
            "lrc {text:?}"
        );
        assert_eq!(
            read(parse_plain(text), text),
            expected(case.get("plain")),
            "plain {text:?}"
        );
        count += 1;
    }
    assert!(count > 1500, "only {count} cases");
}
