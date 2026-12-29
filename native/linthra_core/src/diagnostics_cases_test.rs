//! Replays test/fixtures/diagnostics_cases.txt: server descriptions (a
//! sample of them from fuzzed input), path redactions, cache sizes and whole
//! reports as the Dart `AppDiagnostics` wrote them
//! before it moved here.

use crate::api::diagnostics::DiagnosticsData;
use crate::diagnostics::{describe_server, redact_path, report};
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/diagnostics_cases.txt");

fn text(v: Option<&Value>) -> Option<String> {
    match v {
        None | Some(Value::Null) => None,
        Some(v) => Some(v.as_str().expect("text").to_owned()),
    }
}

fn int(v: Option<&Value>) -> Option<i64> {
    match v {
        None | Some(Value::Null) => None,
        Some(Value::Int(n)) => Some(*n),
        Some(other) => panic!("{other:?}"),
    }
}

fn flag(v: Option<&Value>) -> Option<bool> {
    match v {
        None | Some(Value::Null) => None,
        Some(Value::Bool(b)) => Some(*b),
        Some(other) => panic!("{other:?}"),
    }
}

fn texts(v: Option<&Value>) -> Option<Vec<String>> {
    match v {
        None | Some(Value::Null) => None,
        Some(Value::Array(items)) => Some(
            items
                .iter()
                .map(|i| i.as_str().expect("text").to_owned())
                .collect(),
        ),
        Some(other) => panic!("{other:?}"),
    }
}

fn data(d: &Value) -> DiagnosticsData {
    DiagnosticsData {
        app_version: text(d.get("appVersion")).expect("version"),
        android_version: text(d.get("androidVersion")),
        android_sdk_int: int(d.get("androidSdkInt")),
        android_abis: texts(d.get("androidAbis")),
        flac_decoding: text(d.get("flacDecoding")),
        platform_audio_formats: texts(d.get("platformAudioFormats")),
        device_model: text(d.get("deviceModel")),
        jellyfin_state: text(d.get("jellyfinState")),
        jellyfin_host: text(d.get("jellyfinHost")),
        subsonic_state: text(d.get("subsonicState")),
        subsonic_host: text(d.get("subsonicHost")),
        subsonic_sync_state: text(d.get("subsonicSyncState")),
        subsonic_track_count: int(d.get("subsonicTrackCount")),
        // Newer than the cases.
        webdav_state: None,
        webdav_host: None,
        webdav_sync_state: None,
        webdav_track_count: None,
        library_track_count: int(d.get("libraryTrackCount")),
        unavailable_track_count: int(d.get("unavailableTrackCount")),
        local_folder_selected: flag(d.get("localFolderSelected")),
        local_persisted_permission: flag(d.get("localPersistedPermission")),
        local_scan_files_visited: int(d.get("localScanFilesVisited")),
        local_scan_folders_visited: int(d.get("localScanFoldersVisited")),
        local_scan_audio_candidates: int(d.get("localScanAudioCandidates")),
        local_scan_imported_tracks: int(d.get("localScanImportedTracks")),
        local_scan_skipped_unsupported: int(d.get("localScanSkippedUnsupported")),
        local_scan_read_failures: int(d.get("localScanReadFailures")),
        local_scan_unopenable_names: int(d.get("localScanUnopenableNames")),
        local_scan_recursive: flag(d.get("localScanRecursive")),
        local_supported_extensions: texts(d.get("localSupportedExtensions")),
        local_scan_error: text(d.get("localScanError")),
        cache_used_bytes: int(d.get("cacheUsedBytes")),
        cache_limit_bytes: int(d.get("cacheLimitBytes")),
        playback_output: text(d.get("playbackOutput")),
        playback_status: text(d.get("playbackStatus")),
        current_track_id_hash: text(d.get("currentTrackIdHash")),
        last_error_kind: text(d.get("lastErrorKind")),
        notification_permission: text(d.get("notificationPermission")),
        last_lifecycle_state: text(d.get("lastLifecycleState")),
        playback_state_at_background: text(d.get("playbackStateAtBackground")),
        last_interruption_kind: text(d.get("lastInterruptionKind")),
        cast_available: flag(d.get("castAvailable")).expect("cast"),
        cast_connected: flag(d.get("castConnected")).expect("cast"),
        android_auto_supported: flag(d.get("androidAutoSupported")).expect("auto"),
        offline_cache_enabled: flag(d.get("offlineCacheEnabled")).expect("cache"),
        smart_precache_enabled: flag(d.get("smartPrecacheEnabled")),
    }
}

#[test]
fn replays_every_recorded_case() {
    let (mut servers, mut paths, mut sizes, mut reports) = (0, 0, 0, 0);
    let mut failed = Vec::new();
    for line in CASES.lines() {
        let c = json::parse(line).unwrap_or_else(|| panic!("case {line:?}"));
        let want = text(c.get("out"));
        let got = match c.get("call").and_then(Value::as_str) {
            Some("server") => {
                servers += 1;
                describe_server(text(c.get("in")).as_deref())
            }
            Some("bytes") => {
                sizes += 1;
                int(c.get("in")).map(crate::diagnostics::format_bytes)
            }
            Some("redact") => {
                paths += 1;
                redact_path(text(c.get("in")).as_deref())
            }
            Some("report") => {
                reports += 1;
                Some(report(
                    &data(c.get("data").expect("data")),
                    c.get("playback") == Some(&Value::Bool(true)),
                    c.get("cache") == Some(&Value::Bool(true)),
                ))
            }
            other => panic!("unknown call {other:?}"),
        };
        if got != want {
            failed.push(format!("{line}\n  got {got:?}"));
        }
    }
    assert!(
        failed.is_empty(),
        "{} failed:\n{}",
        failed.len(),
        failed
            .iter()
            .take(15)
            .cloned()
            .collect::<Vec<_>>()
            .join("\n")
    );
    assert!(servers > 7000 && paths > 10 && sizes > 500 && reports > 500);
}

#[test]
fn the_webdav_lines_name_no_server() {
    let bare = json::parse(
        r#"{"appVersion":"1","castAvailable":false,"castConnected":false,
            "androidAutoSupported":false,"offlineCacheEnabled":true}"#,
    )
    .unwrap();
    let without = report(&data(&bare), true, true);
    assert!(!without.contains("WebDAV"), "{without}");
    let used = DiagnosticsData {
        webdav_state: Some("connected".into()),
        webdav_host: Some("https://me@nas.example:5006/dav/Private".into()),
        webdav_sync_state: Some("ok (12 songs)".into()),
        webdav_track_count: Some(12),
        ..data(&bare)
    };
    let with = report(&used, true, true);
    let lines: Vec<&str> = with.lines().filter(|l| l.contains("WebDAV")).collect();
    assert_eq!(
        lines,
        [
            "WebDAV: connected",
            "WebDAV server: https, unknown network (hostname), custom port",
            "WebDAV sync: ok (12 songs)",
            "WebDAV tracks: 12",
        ]
    );
}
