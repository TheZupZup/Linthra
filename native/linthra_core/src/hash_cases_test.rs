//! Replays test/fixtures/sha256_cases.txt: what Dart's `sha256.convert` made of
//! each text, and of each list of rows hashed as lines (the Plex library
//! signature).

use crate::hash::sha256_hex;
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/sha256_cases.txt");

#[test]
fn every_recorded_digest_is_the_same() {
    let mut count = 0;
    for case in CASES.lines() {
        let case = json::parse(case).expect("a JSON case");
        let expected = case.get("h").and_then(Value::as_str).expect("digest");
        let got = match (case.get("s"), case.get("rows")) {
            (Some(Value::String(text)), _) => sha256_hex(text.as_bytes()),
            // Rows hashed as lines: each followed by a newline.
            (_, Some(Value::Array(rows))) => {
                let mut bytes = Vec::new();
                for row in rows {
                    bytes.extend_from_slice(row.as_str().expect("row").as_bytes());
                    bytes.push(b'\n');
                }
                sha256_hex(&bytes)
            }
            _ => panic!("a case is a text or rows"),
        };
        assert_eq!(got, expected, "{case:?}");
        count += 1;
    }
    assert!(count > 800, "only {count} cases");
}
