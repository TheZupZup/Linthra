//! Replays test/fixtures/stream_probe_cases.txt, what the Dart rules made of
//! each `Content-Type` and of each stream probe before they moved here.

use crate::media::is_document;
use crate::subsonic::json::{self, Value};
use crate::subsonic::verdict::{stream, Problem};

const CASES: &str = include_str!("../../../test/fixtures/stream_probe_cases.txt");

fn problem(kind: &str) -> Problem {
    match kind {
        "notSubsonic" => Problem::NotSubsonic,
        "unauthorized" => Problem::Unauthorized,
        "streamUnavailable" => Problem::StreamUnavailable,
        "serverError" => Problem::ServerError,
        "unsupportedResponse" => Problem::UnsupportedResponse,
        other => panic!("unexpected kind {other}"),
    }
}

#[test]
fn every_recorded_type_and_probe_reads_the_same() {
    let mut count = 0;
    for line in CASES.lines() {
        let case = json::parse(line).expect("a JSON case");
        let content_type = case.get("type").and_then(Value::as_str);
        if let Some(Value::Bool(document)) = case.get("document") {
            assert_eq!(is_document(content_type), *document, "{line}");
        } else {
            let status = match case.get("status") {
                Some(Value::Int(s)) => u16::try_from(*s).expect("a status"),
                _ => panic!("no status in {line}"),
            };
            let got = stream(status, content_type)
                .err()
                .map(|r| (r.problem, r.status));
            let expected = match case.get("result") {
                Some(Value::Array(r)) => {
                    let kind = r.first().and_then(Value::as_str).expect("kind");
                    let status = match r.get(1) {
                        Some(Value::Int(s)) => Some(u16::try_from(*s).expect("a status")),
                        _ => None,
                    };
                    Some((problem(kind), status))
                }
                _ => None,
            };
            assert_eq!(got, expected, "{line}");
        }
        count += 1;
    }
    assert!(count >= 1400, "only {count} cases");
}
