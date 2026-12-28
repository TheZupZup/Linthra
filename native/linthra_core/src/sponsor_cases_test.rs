//! Replays test/fixtures/github_sponsor_cases.txt, what the Dart sponsor
//! client made of GitHub's answers before reading them moved here.

use crate::sponsor::{self, Failure, Poll};
use crate::subsonic::json::{self, Value};

/// The sentence the Dart client showed for `failure`, which the fixture
/// recorded. The app words failures itself now (`GitHubSponsorFault`); this
/// only proves each recorded answer still comes to the same failure.
fn recorded_message(failure: &Failure) -> String {
    match failure {
        Failure::Http(status) => format!("GitHub returned HTTP {status}."),
        Failure::InvalidResponse => "GitHub returned an invalid response.".into(),
        Failure::MissingField(key) => format!("GitHub response is missing {key}."),
        Failure::Authorization {
            description: Some(description),
            ..
        } => description.clone(),
        Failure::Authorization { error, .. } => format!("GitHub authorization failed: {error}."),
        Failure::CodeExpired => "The GitHub sign-in code expired. Start again.".into(),
        Failure::AccessDenied => "GitHub sign-in was cancelled.".into(),
        Failure::NoToken => "GitHub did not return an access token.".into(),
        Failure::TokenRefused => "The saved GitHub authorization is no longer valid.".into(),
        Failure::NotVerified => "GitHub could not verify the sponsorship.".into(),
        Failure::SponsorAccountNotFound => {
            "The GitHub sponsor account TheZupZup was not found.".into()
        }
    }
}

const CASES: &str = include_str!("../../../test/fixtures/github_sponsor_cases.txt");

fn text(v: Option<&Value>) -> String {
    v.and_then(Value::as_str).unwrap_or_default().to_string()
}

#[test]
fn replays_every_recorded_answer() {
    let mut replayed = 0;
    let mut crashes = 0;
    for line in CASES.lines() {
        let c = json::parse(line).expect("case");
        let call = text(c.get("call"));
        let status = match c.get("status") {
            Some(Value::Int(n)) => *n,
            _ => panic!("status"),
        };
        let body = text(c.get("body"));
        let body = body.as_bytes();
        let want = c.get("result").expect("result");
        let threw = want.get("threw").is_some();
        crashes += usize::from(threw);
        replayed += 1;
        let want_error = want.get("error").and_then(|e| e.as_str().map(String::from));
        match call.as_str() {
            "device" => match sponsor::device_code(status, body) {
                Ok(g) => {
                    if threw {
                        continue;
                    }
                    let Value::Array(w) = want else {
                        panic!("{line}")
                    };
                    assert_eq!(w[1].as_str(), Some(g.device_code.as_str()), "{line}");
                    assert_eq!(w[2].as_str(), Some(g.user_code.as_str()), "{line}");
                    assert_eq!(w[4], Value::Int(g.expires_in), "{line}");
                    assert_eq!(w[5], Value::Int(g.interval), "{line}");
                }
                Err(f) => {
                    // A crash recorded here is a wrong-typed `error` the
                    // client threw on; reading it as absent is the change.
                    if !threw {
                        assert_eq!(want_error, Some(recorded_message(&f)), "{line}");
                    }
                }
            },
            "poll" => {
                let got = sponsor::poll(status, body);
                if threw {
                    continue;
                }
                match (&got, want) {
                    (Poll::Pending, Value::String(w)) => assert_eq!(w, "continue", "{line}"),
                    (Poll::SlowDown, Value::String(w)) => assert_eq!(w, "slow_down", "{line}"),
                    (Poll::Token(t), Value::String(w)) => {
                        assert_eq!(w, &format!("token:{t}"), "{line}")
                    }
                    (Poll::Failed(f), _) => {
                        assert_eq!(want_error, Some(recorded_message(f)), "{line}")
                    }
                    _ => panic!("{line}: {got:?}"),
                }
            }
            "verify" => match sponsor::verification(status, body) {
                Ok(v) => {
                    let Value::Array(w) = want else {
                        panic!("{line}")
                    };
                    assert_eq!(w[1].as_str(), Some(v.login.as_str()), "{line}");
                    assert_eq!(
                        w[2],
                        Value::Bool(v.has_active_monthly_sponsorship),
                        "{line}"
                    );
                }
                Err(f) => assert_eq!(want_error, Some(recorded_message(&f)), "{line}"),
            },
            other => panic!("unknown call {other}"),
        }
    }
    assert_eq!(replayed, 693);
    assert_eq!(crashes, 55);
}

#[test]
fn a_wrong_typed_error_reads_as_absent() {
    let body = br#"{"device_code":"d","user_code":"u","verification_uri":"v","expires_in":9,"interval":5,"error":true}"#;
    assert!(sponsor::device_code(200, body).is_ok());
    assert_eq!(
        sponsor::poll(200, br#"{"error":5}"#),
        Poll::Failed(Failure::NoToken)
    );
    assert_eq!(
        sponsor::poll(
            200,
            br#"{"access_token":5,"error":"authorization_pending"}"#
        ),
        Poll::Pending
    );
}
