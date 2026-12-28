//! Replays test/fixtures/store_document_cases.txt: documents of the play
//! history, library-added and track-move stores with what the Dart stores
//! read out of each before reading moved here.
//!
//! 17 of the recorded documents crashed the Dart stores: a time of exactly
//! -2^63 milliseconds, whose `abs()` wrapped past the bound and was handed
//! to `DateTime`, which threw. Such an entry is left out now.

use crate::store_documents as docs;
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/store_document_cases.txt");

fn text(v: &Value) -> &str {
    v.as_str().expect("text")
}

fn int(v: &Value) -> i64 {
    match v {
        Value::Int(n) => *n,
        other => panic!("{other:?}"),
    }
}

fn rows(v: &Value) -> &[Value] {
    match v {
        Value::Array(rows) => rows,
        other => panic!("{other:?}"),
    }
}

#[test]
fn replays_every_recorded_document() {
    let (mut replayed, mut crashes) = (0, 0);
    for line in CASES.lines() {
        let case = json::parse(line).expect("case");
        let kind = text(case.get("kind").expect("kind"));
        let body = text(case.get("body").expect("body"));
        let want = case.get("result").expect("result");
        replayed += 1;
        if want.get("threw").is_some() {
            crashes += 1;
            continue;
        }
        match kind {
            "history" => {
                let got: Vec<(String, i64, i64)> = docs::play_history(body)
                    .into_iter()
                    .map(|s| (s.key, s.count, s.last_played_ms))
                    .collect();
                let want: Vec<(String, i64, i64)> = rows(want)
                    .iter()
                    .map(|r| {
                        let r = rows(r);
                        (text(&r[0]).to_string(), int(&r[1]), int(&r[2]))
                    })
                    .collect();
                assert_eq!(got, want, "{line}");
            }
            "added" => {
                let want: Vec<(String, i64)> = rows(want)
                    .iter()
                    .map(|r| {
                        let r = rows(r);
                        (text(&r[0]).to_string(), int(&r[1]))
                    })
                    .collect();
                assert_eq!(docs::library_added(body), want, "{line}");
            }
            "moves" => match (docs::pending_moves(body), want) {
                (None, Value::String(w)) => assert_eq!(w, "corrupt", "{line}"),
                (Some(got), Value::Array(w)) => {
                    assert_eq!(got.len(), w.len(), "{line}");
                    for (g, w) in got.iter().zip(w) {
                        let w = rows(w);
                        assert_eq!(g.from, text(&w[0]), "{line}");
                        assert_eq!(g.to, text(&w[1]), "{line}");
                        let wt: Vec<&str> = rows(&w[2]).iter().map(text).collect();
                        assert_eq!(g.targets.iter().map(String::as_str).collect::<Vec<_>>(), wt);
                    }
                }
                (got, _) => panic!("{line}: {got:?}"),
            },
            other => panic!("unknown kind {other}"),
        }
    }
    assert_eq!(replayed, 1200);
    assert_eq!(crashes, 17);
}

#[test]
fn the_earliest_time_is_left_out_not_read() {
    let doc = r#"{"a":{"c":1,"t":-9223372036854775808},"b":{"c":1,"t":5}}"#;
    let got = docs::play_history(doc);
    assert_eq!(got.len(), 1);
    assert_eq!(got[0].key, "b");
}
