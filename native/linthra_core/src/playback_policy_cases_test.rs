//! Replays test/fixtures/playback_policy_cases.txt: ReplayGain volumes and
//! recently-played records, with what the Dart models answered before the
//! rules moved here. Numbers are IEEE-754 bit patterns in
//! hex, so a NaN or a last-digit difference can't hide.

use crate::recent_history;
use crate::replay_gain::{linear_volume, Gain};
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/playback_policy_cases.txt");

fn float(v: &Value) -> f64 {
    f64::from_bits(u64::from_str_radix(v.as_str().expect("bits"), 16).expect("hex"))
}

fn optional(v: Option<&Value>) -> Option<f64> {
    match v {
        Some(Value::Null) | None => None,
        Some(v) => Some(float(v)),
    }
}

fn texts(v: &Value) -> Vec<String> {
    match v {
        Value::Array(items) => items
            .iter()
            .map(|i| i.as_str().expect("text").to_string())
            .collect(),
        other => panic!("{other:?}"),
    }
}

#[test]
fn replays_every_recorded_case() {
    let (mut gains, mut records) = (0, 0);
    for line in CASES.lines() {
        let c = json::parse(line).expect("case");
        let want = c.get("result").expect("result");
        match c.get("call").and_then(Value::as_str) {
            Some("gain") => {
                let got = linear_volume(
                    Gain {
                        track_gain_db: optional(c.get("tg")),
                        track_peak: optional(c.get("tp")),
                        album_gain_db: optional(c.get("ag")),
                        album_peak: optional(c.get("ap")),
                    },
                    c.get("album") == Some(&Value::Bool(true)),
                    float(c.get("max").expect("max")),
                );
                let want = float(want);
                // The same bits, or both NaN (whose payload nobody reads).
                assert!(
                    got.to_bits() == want.to_bits() || (got.is_nan() && want.is_nan()),
                    "{line}: {got:?}"
                );
                gains += 1;
            }
            Some("history") => {
                let existing = texts(c.get("existing").expect("existing"));
                let uri = c.get("uri").and_then(Value::as_str).expect("uri");
                let Some(Value::Int(limit)) = c.get("limit") else {
                    panic!("limit")
                };
                let got: Vec<String> = match recent_history::record(&existing, uri, *limit as usize)
                {
                    Some(keep) => std::iter::once(uri.to_string())
                        .chain(keep.into_iter().map(|i| existing[i].clone()))
                        .collect(),
                    None => existing.clone(),
                };
                assert_eq!(got, texts(want), "{line}");
                records += 1;
            }
            other => panic!("unknown call {other:?}"),
        }
    }
    assert_eq!((gains, records), (3000, 1500));
}
