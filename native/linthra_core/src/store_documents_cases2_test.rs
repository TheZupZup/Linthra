//! Replays test/fixtures/store_document_cases_2.txt: favourites and playlist
//! documents with what the Dart stores read out of each before reading moved
//! here. The playlists' source, sync state and dates are mapped in Dart, so
//! they are left out.

use crate::store_documents as docs;
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/store_document_cases_2.txt");

fn rows(v: &Value) -> &[Value] {
    match v {
        Value::Array(rows) => rows,
        other => panic!("{other:?}"),
    }
}

fn text(v: &Value) -> Option<String> {
    v.as_str().map(String::from)
}

fn texts(v: &Value) -> Vec<String> {
    rows(v).iter().map(|v| text(v).expect("text")).collect()
}

fn pairs(v: &Value) -> Vec<(String, Value)> {
    rows(v)
        .iter()
        .map(|p| (text(&rows(p)[0]).expect("key"), rows(p)[1].clone()))
        .collect()
}

#[test]
fn replays_every_recorded_document() {
    let mut replayed = 0;
    for line in CASES.lines() {
        let case = json::parse(line).expect("case");
        let kind = case.get("kind").and_then(Value::as_str).expect("kind");
        let body = case.get("body").and_then(Value::as_str).expect("body");
        let want = case.get("result").expect("result");
        replayed += 1;
        match kind {
            "favorites" => {
                let got = docs::favorites(body).unwrap_or_default();
                let w = rows(want);
                assert_eq!(got.local, texts(&w[0]), "{line}");
                assert_eq!(got.remote, texts(&w[1]), "{line}");
                let pending: Vec<(String, Value)> = got
                    .pending
                    .iter()
                    .map(|(k, v)| (k.clone(), Value::Bool(*v)))
                    .collect();
                assert_eq!(pending, pairs(&w[2]), "{line}");
                let owners: Vec<(String, Value)> = got
                    .owners
                    .iter()
                    .map(|(k, v)| (k.clone(), Value::String(v.clone())))
                    .collect();
                assert_eq!(owners, pairs(&w[3]), "{line}");
            }
            "playlists" => {
                let got = docs::playlists(body);
                let want = rows(want);
                assert_eq!(got.len(), want.len(), "{line}");
                for (g, w) in got.iter().zip(want) {
                    let w = rows(w);
                    assert_eq!(Some(&g.id), text(&w[0]).as_ref(), "{line}");
                    assert_eq!(Some(&g.name), text(&w[1]).as_ref(), "{line}");
                    assert_eq!(g.description, text(&w[2]), "{line}");
                    assert_eq!(g.remote_id, text(&w[4]), "{line}");
                    assert_eq!(g.track_ids, texts(&w[5]), "{line}");
                    assert_eq!(g.last_sync_error, text(&w[9]), "{line}");
                    assert_eq!(g.owner, text(&w[10]), "{line}");
                    let origins: Vec<(String, Value)> = g
                        .origins
                        .iter()
                        .map(|(k, v)| (k.clone(), Value::String(v.clone())))
                        .collect();
                    assert_eq!(origins, pairs(&w[11]), "{line}");
                }
            }
            other => panic!("unknown kind {other}"),
        }
    }
    assert_eq!(replayed, 1000);
}
