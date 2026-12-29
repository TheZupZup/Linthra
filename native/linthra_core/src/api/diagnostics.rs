//! The diagnostics report for Dart: `AppDiagnostics`
//! (lib/core/diagnostics/app_diagnostics.dart). See `crate::diagnostics`.

use flutter_rust_bridge::frb;

use crate::diagnostics;

/// Everything the report can show, all of it safe to paste into a public
/// issue: counts, flags, enum names and labels the app chose. The two hosts
/// are only ever described, never copied (`describe_diagnostics_server`).
pub struct DiagnosticsData {
    pub app_version: String,
    pub android_version: Option<String>,
    pub android_sdk_int: Option<i64>,
    pub android_abis: Option<Vec<String>>,
    pub flac_decoding: Option<String>,
    pub platform_audio_formats: Option<Vec<String>>,
    pub device_model: Option<String>,
    pub jellyfin_state: Option<String>,
    pub jellyfin_host: Option<String>,
    pub subsonic_state: Option<String>,
    pub subsonic_host: Option<String>,
    pub subsonic_sync_state: Option<String>,
    pub subsonic_track_count: Option<i64>,
    pub webdav_state: Option<String>,
    pub webdav_host: Option<String>,
    pub webdav_sync_state: Option<String>,
    pub webdav_track_count: Option<i64>,
    pub library_track_count: Option<i64>,
    pub unavailable_track_count: Option<i64>,
    pub local_folder_selected: Option<bool>,
    pub local_persisted_permission: Option<bool>,
    pub local_scan_files_visited: Option<i64>,
    pub local_scan_folders_visited: Option<i64>,
    pub local_scan_audio_candidates: Option<i64>,
    pub local_scan_imported_tracks: Option<i64>,
    pub local_scan_skipped_unsupported: Option<i64>,
    pub local_scan_read_failures: Option<i64>,
    pub local_scan_unopenable_names: Option<i64>,
    pub local_scan_recursive: Option<bool>,
    pub local_supported_extensions: Option<Vec<String>>,
    pub local_scan_error: Option<String>,
    pub cache_used_bytes: Option<i64>,
    pub cache_limit_bytes: Option<i64>,
    pub playback_output: Option<String>,
    pub playback_status: Option<String>,
    pub current_track_id_hash: Option<String>,
    pub last_error_kind: Option<String>,
    pub notification_permission: Option<String>,
    pub last_lifecycle_state: Option<String>,
    pub playback_state_at_background: Option<String>,
    pub last_interruption_kind: Option<String>,
    pub cast_available: bool,
    pub cast_connected: bool,
    pub android_auto_supported: bool,
    pub offline_cache_enabled: bool,
    pub smart_precache_enabled: Option<bool>,
}

/// The report's text. A panic gives a report that says so under the app
/// version, rather than nothing to paste.
#[frb(sync)]
pub fn diagnostics_report(
    data: DiagnosticsData,
    include_playback: bool,
    include_cache: bool,
) -> String {
    crate::ffi::fail_safe(
        || diagnostics::report(&data, include_playback, include_cache),
        || diagnostics::report_unavailable(&data),
    )
}

/// A server address in fixed words. A panic leaves the line out: nothing
/// of the address is ever written on a guess.
#[frb(sync)]
pub fn describe_diagnostics_server(value: Option<String>) -> Option<String> {
    crate::ffi::fail_safe(|| diagnostics::describe_server(value.as_deref()), || None)
}

/// A local path cut to its last name. A panic hides the whole path.
#[frb(sync)]
pub fn redact_diagnostics_path(path: Option<String>) -> Option<String> {
    crate::ffi::fail_safe(
        || diagnostics::redact_path(path.as_deref()),
        || path.as_ref().map(|_| "…".to_owned()),
    )
}

/// `CacheSize.formatBytes`: `4 GB`, `1.5 GB`, `512 MB`. A panic gives the
/// plain byte count.
#[frb(sync)]
pub fn format_cache_bytes(bytes: i64) -> String {
    crate::ffi::fail_safe(|| diagnostics::format_bytes(bytes), || format!("{bytes} B"))
}
