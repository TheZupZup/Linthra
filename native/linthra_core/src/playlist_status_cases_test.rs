//! Replays test/fixtures/playlist_status_cases.txt, recorded from the Dart
//! repository's status rules before they moved here; the Dart repository
//! (test/data/repositories/playlist_status_cases_test.dart) replays it too.
//!
//! A status is `source state error remoteId owner`, `-` for none. What a
//! change fills in is the recorder's: `m` for the message of what failed,
//! `u` for a create the app closed on, `n` for the server id an answer came
//! with, and `a` for the account signed in.

use crate::playlist_status::{
    awaits_create, clean, create_answered, created, failed_create, step, Change, ErrorChange,
    OwnerChange, Status, Step, SyncState,
};
use crate::playlists::{Key, Source};

const CASES: &str = include_str!("../../../test/fixtures/playlist_status_cases.txt");

fn key(s: &str) -> Key {
    s.encode_utf16().collect()
}

fn source(field: &str) -> Source {
    match field {
        "local" => Source::Local,
        "jellyfin" => Source::Jellyfin,
        "subsonic" => Source::Subsonic,
        other => panic!("unknown source {other:?}"),
    }
}

fn source_name(s: Source) -> &'static str {
    match s {
        Source::Local => "local",
        Source::Jellyfin => "jellyfin",
        Source::Subsonic => "subsonic",
    }
}

fn state(field: &str) -> SyncState {
    match field {
        "localOnly" => SyncState::LocalOnly,
        "synced" => SyncState::Synced,
        "pendingCreate" => SyncState::PendingCreate,
        "pendingUpdate" => SyncState::PendingUpdate,
        "pendingDelete" => SyncState::PendingDelete,
        "syncFailed" => SyncState::SyncFailed,
        other => panic!("unknown state {other:?}"),
    }
}

fn state_name(s: SyncState) -> &'static str {
    match s {
        SyncState::LocalOnly => "localOnly",
        SyncState::Synced => "synced",
        SyncState::PendingCreate => "pendingCreate",
        SyncState::PendingUpdate => "pendingUpdate",
        SyncState::PendingDelete => "pendingDelete",
        SyncState::SyncFailed => "syncFailed",
    }
}

fn opt(field: &str) -> Option<&str> {
    (field != "-").then_some(field)
}

/// A recorded status, and its error, server id and owner as written.
struct Recorded<'a> {
    status: Status,
    error: Option<&'a str>,
    remote: Option<&'a str>,
    owner: Option<&'a str>,
}

fn recorded(field: &str) -> Recorded<'_> {
    let f: Vec<&str> = field.split(' ').collect();
    assert_eq!(f.len(), 5, "bad status {field:?}");
    Recorded {
        status: Status {
            source: source(f[0]),
            state: state(f[1]),
            error: opt(f[2]).is_some(),
            bound: opt(f[3]).is_some(),
            owner: opt(f[4]).map(key),
        },
        error: opt(f[2]),
        remote: opt(f[3]),
        owner: opt(f[4]),
    }
}

/// The status `change` leaves, written as the recorder wrote it.
fn applied(r: &Recorded, change: Change, message: &str, account: Option<&str>) -> String {
    let error = match change.error {
        ErrorChange::Keep => r.error,
        ErrorChange::Clear => None,
        ErrorChange::Set => Some(message),
    };
    let remote = if change.bind { Some("n") } else { r.remote };
    let owner = match change.owner {
        OwnerChange::Keep => r.owner,
        OwnerChange::Clear => None,
        OwnerChange::Account => account,
    };
    format!(
        "new {} {} {} {} {}",
        source_name(change.source),
        state_name(change.state),
        error.unwrap_or("-"),
        remote.unwrap_or("-"),
        owner.unwrap_or("-"),
    )
}

fn outcome(r: &Recorded, change: Option<Change>, message: &str) -> String {
    change.map_or_else(|| "same".to_string(), |c| applied(r, c, message, Some("a")))
}

#[test]
fn replays_every_recorded_case() {
    let mut replayed = 0;
    for line in CASES.lines() {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.split('\t').collect();
        assert_eq!(f.len(), 4, "bad case line {line:?}");
        let got = if f[0] == "new" {
            let args: Vec<&str> = f[1].split(' ').collect();
            let blank = Recorded {
                status: Status {
                    source: Source::Local,
                    state: SyncState::LocalOnly,
                    error: false,
                    bound: false,
                    owner: None,
                },
                error: None,
                remote: None,
                owner: None,
            };
            let change = created(source(args[0]), opt(args[1]).is_some());
            applied(&blank, change, "", opt(args[1]))
                .trim_start_matches("new ")
                .to_string()
        } else {
            let r = recorded(f[2]);
            let s = &r.status;
            match f[0] {
                "loaded" => outcome(&r, step(s, Step::Loaded), "u"),
                "pushLanded" => outcome(&r, step(s, Step::PushLanded), "m"),
                "pushFailed" => outcome(&r, step(s, Step::PushFailed), "m"),
                "retryCreate" => outcome(&r, step(s, Step::RetryCreate), "m"),
                "adopted" => outcome(&r, step(s, Step::Adopted), "m"),
                "asDevice" => outcome(&r, step(s, Step::AsDevice), "m"),
                "awaitsCreate" => awaits_create(s).to_string(),
                "merge" => format!("{} {}", clean(s), failed_create(s)),
                "createLanded" | "createFailed" => {
                    let args: Vec<&str> = f[1].split(' ').collect();
                    let sent_owner = opt(args[1]).map(key);
                    let change = create_answered(
                        s,
                        source(args[0]),
                        sent_owner.as_ref(),
                        args[2] == "true",
                        f[0] == "createLanded",
                    );
                    outcome(&r, change, "m")
                }
                other => panic!("unknown step {other:?}"),
            }
        };
        assert_eq!(got, f[3], "case {line:?}");
        replayed += 1;
    }
    // 6 creates, then 216 statuses each with 8 steps and 36 create answers.
    assert_eq!(replayed, 6 + 216 * (8 + 36));
}
