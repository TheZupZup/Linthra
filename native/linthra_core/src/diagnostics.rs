//! The diagnostics report (Settings ▸ Diagnostics, and the bug report built
//! from it), for `AppDiagnostics` (lib/core/diagnostics/app_diagnostics.dart).
//!
//! The report usually ends up in a public issue, so it is secret-free by
//! construction: every line is a fixed label with a count, a flag or an enum
//! name the app already chose, and the server addresses are described in
//! fixed words ([describe_server]) without copying anything out of them.
//! test/fixtures/diagnostics_cases.txt holds what the Dart version answered.

pub(crate) mod uri;

use crate::api::diagnostics::DiagnosticsData;

/// The multi-line report. Only the app version is always there; every other
/// line is written only when its value is known. `include_playback` and
/// `include_cache` drop the playback and cache lines (the bug report's
/// toggles).
pub fn report(data: &DiagnosticsData, include_playback: bool, include_cache: bool) -> String {
    let mut lines: Vec<String> = vec![
        "Linthra diagnostics".into(),
        format!("App version: {}", data.app_version),
    ];
    let mut add = |label: &str, value: &str| lines.push(format!("{label}: {value}"));
    if let Some(v) = known(&data.android_version) {
        add("Android", v);
    }
    if let Some(sdk) = data.android_sdk_int {
        add("Android SDK", &sdk.to_string());
    }
    if let Some(abis) = data.android_abis.as_ref().filter(|a| !a.is_empty()) {
        add("ABI", &abis.join(", "));
    }
    if let Some(v) = known(&data.flac_decoding) {
        add("FLAC decoding", v);
    }
    if let Some(formats) = &data.platform_audio_formats {
        let list = if formats.is_empty() {
            "none".to_owned()
        } else {
            formats.join(", ")
        };
        add("Platform audio decoders", &list);
    }
    if let Some(v) = known(&data.device_model) {
        add("Device", v);
    }
    if let Some(v) = &data.jellyfin_state {
        add("Jellyfin", v);
    }
    if let Some(v) = describe_server(data.jellyfin_host.as_deref()) {
        add("Jellyfin server", &v);
    }
    if let Some(v) = &data.subsonic_state {
        add("Subsonic", v);
    }
    if let Some(v) = describe_server(data.subsonic_host.as_deref()) {
        add("Subsonic server", &v);
    }
    if let Some(v) = known(&data.subsonic_sync_state) {
        add("Subsonic sync", v);
    }
    if let Some(count) = data.subsonic_track_count {
        add("Subsonic tracks", &count.to_string());
    }
    if let Some(v) = known(&data.webdav_state) {
        add("WebDAV", v);
    }
    if let Some(v) = describe_server(data.webdav_host.as_deref()) {
        add("WebDAV server", &v);
    }
    if let Some(v) = known(&data.webdav_sync_state) {
        add("WebDAV sync", v);
    }
    if let Some(count) = data.webdav_track_count {
        add("WebDAV tracks", &count.to_string());
    }
    if let Some(count) = data.library_track_count {
        add("Library tracks", &count.to_string());
    }
    if let Some(count) = data.unavailable_track_count.filter(|c| *c > 0) {
        add(
            "Unavailable tracks (hidden, not deleted)",
            &count.to_string(),
        );
    }
    if let Some(selected) = data.local_folder_selected {
        add(
            "Local folder",
            if selected { "selected" } else { "not selected" },
        );
    }
    if let Some(persisted) = data.local_persisted_permission {
        add(
            "Local folder access",
            if persisted {
                "persisted"
            } else {
                "not persisted"
            },
        );
    }
    if data.local_scan_files_visited.is_some() {
        add("Local scan", &local_scan_counts(data));
    }
    if let Some(recursive) = data.local_scan_recursive {
        add("Local scan recursive", yes_no(recursive));
    }
    if let Some(types) = data
        .local_supported_extensions
        .as_ref()
        .filter(|t| !t.is_empty())
    {
        add("Local supported types", &types.join(", "));
    }
    if let Some(v) = known(&data.local_scan_error) {
        add("Local scan error", v);
    } else if data.local_scan_files_visited.is_some() {
        add("Local scan status", "ok");
    }
    if include_cache {
        if let (Some(used), Some(limit)) = (data.cache_used_bytes, data.cache_limit_bytes) {
            add(
                "Cache",
                &format!("{} of {}", format_bytes(used), format_bytes(limit)),
            );
        }
    }
    if include_playback {
        if let Some(v) = &data.playback_output {
            add("Playback output", v);
        }
        if let Some(v) = &data.playback_status {
            add("Playback state", v);
        }
        if let Some(v) = &data.current_track_id_hash {
            add("Current track", v);
        }
        if let Some(v) = &data.playback_state_at_background {
            add("Playback at last background", v);
        }
    }
    if let Some(v) = known(&data.last_lifecycle_state) {
        add("Last lifecycle", v);
    }
    if let Some(v) = known(&data.notification_permission) {
        add("Notification permission", v);
    }
    add(
        "Last error",
        data.last_error_kind.as_deref().unwrap_or("none"),
    );
    if include_playback {
        if let Some(v) = known(&data.last_interruption_kind) {
            add("Last interruption", v);
        }
    }
    add("Cast available", yes_no(data.cast_available));
    add("Cast connected", yes_no(data.cast_connected));
    add(
        "Android Auto supported",
        yes_no(data.android_auto_supported),
    );
    add(
        "Offline cache",
        enabled_disabled(data.offline_cache_enabled),
    );
    if let Some(on) = data.smart_precache_enabled {
        add("Smart pre-cache", enabled_disabled(on));
    }
    lines.join("\n")
}

/// What a report says when building it panicked: who it is from, and that
/// the rest is missing, rather than nothing to paste into an issue.
pub fn report_unavailable(data: &DiagnosticsData) -> String {
    format!(
        "Linthra diagnostics\nApp version: {}\nReport: unavailable",
        data.app_version
    )
}

/// How many files and folders the last scan walked and what became of
/// them. Counts only, never a path or a name.
fn local_scan_counts(data: &DiagnosticsData) -> String {
    let audio = data.local_scan_audio_candidates.unwrap_or(0);
    let mut counts = format!(
        "visited {} files, {} folders, audio {audio}, imported {}, skipped {}, read failures {}",
        data.local_scan_files_visited.unwrap_or(0),
        data.local_scan_folders_visited.unwrap_or(0),
        data.local_scan_imported_tracks.unwrap_or(audio),
        data.local_scan_skipped_unsupported.unwrap_or(0),
        data.local_scan_read_failures.unwrap_or(0),
    );
    let unopenable = data.local_scan_unopenable_names.unwrap_or(0);
    if unopenable > 0 {
        counts.push_str(&format!(", unopenable names {unopenable}"));
    }
    counts
}

const KB: i64 = 1024;
const MB: i64 = 1024 * KB;
const GB: i64 = 1024 * MB;

/// `CacheSize.formatBytes`: `512 MB`, `1.5 GB`, `0 B`. Whole numbers drop
/// the decimal, others keep one, rounded half up as `toStringAsFixed` does
/// (Rust's formatter rounds half to even, and 1.25 GB is exact).
pub fn format_bytes(bytes: i64) -> String {
    if bytes < KB {
        return format!("{bytes} B");
    }
    let (unit, name) = if bytes >= GB {
        (GB, "GB")
    } else if bytes >= MB {
        (MB, "MB")
    } else {
        (KB, "KB")
    };
    // Dart divides the double nearest `bytes`; a power of two divides it
    // exactly, so the integer arithmetic below sees the same value.
    let exact = bytes as f64 as i128;
    let unit = i128::from(unit);
    if exact % unit == 0 {
        return format!("{} {name}", exact / unit);
    }
    let scaled = exact * 10;
    let mut tenths = scaled / unit;
    if (scaled % unit) * 2 >= unit {
        tenths += 1;
    }
    format!("{}.{} {name}", tenths / 10, tenths % 10)
}

/// The value when it is there and not empty.
fn known(value: &Option<String>) -> Option<&str> {
    value.as_deref().filter(|v| !v.is_empty())
}

fn yes_no(value: bool) -> &'static str {
    if value {
        "yes"
    } else {
        "no"
    }
}

fn enabled_disabled(value: bool) -> &'static str {
    if value {
        "enabled"
    } else {
        "disabled"
    }
}

/// A server address in fixed words: its scheme, the kind of network it is
/// on and whether it names a port of its own, e.g. `https, public network,
/// default port`. None when the address is empty or has no host.
///
/// Nothing is copied out of the address: not the host, the port number,
/// the user, the path or the query. The network is only named when the
/// address proves it (an IP literal in a known range, `localhost`, an mDNS
/// `.local` name); any other name could resolve anywhere. The address is
/// read as Dart's `Uri.tryParse` reads it, and again as a bare authority
/// when that finds no host (`music.example.com:8096`).
pub fn describe_server(value: Option<&str>) -> Option<String> {
    let trimmed = crate::dart_str::trim(value?);
    if trimmed.is_empty() {
        return None;
    }
    let parsed = uri::parse(trimmed)
        .filter(|u| !u.host.is_empty())
        .or_else(|| uri::parse(&format!("//{trimmed}")))
        .filter(|u| !u.host.is_empty())?;
    let scheme = match parsed.scheme.as_str() {
        "http" | "https" => parsed.scheme.as_str(),
        _ => "unknown scheme",
    };
    let port = if parsed.has_port {
        "custom port"
    } else {
        "default port"
    };
    Some(format!("{scheme}, {}, {port}", network_kind(&parsed.host)))
}

fn network_kind(host: &str) -> &'static str {
    let ip = if host.contains(':') {
        let address = host.split('%').next().unwrap_or("");
        uri::parse_ipv6(address).map(Ip::V6)
    } else {
        uri::parse_ipv4(host).map(Ip::V4)
    };
    match ip {
        Some(Ip::V4(ip)) => ipv4_network(ip),
        Some(Ip::V6(ip)) => ipv6_network(ip),
        None if host == "localhost" => "loopback",
        None if host.ends_with(".local") => "local network (.local name)",
        None => "unknown network (hostname)",
    }
}

enum Ip {
    V4([u8; 4]),
    V6([u8; 16]),
}

fn ipv4_network([a, b, ..]: [u8; 4]) -> &'static str {
    if a == 127 {
        return "loopback";
    }
    if a == 10
        || (a == 172 && (16..=31).contains(&b))
        || (a == 192 && b == 168)
        || (a == 169 && b == 254)
    {
        return "local network";
    }
    // The RFC 6598 shared space: carrier-grade NAT, and Tailscale's range.
    if a == 100 && (64..=127).contains(&b) {
        return "VPN/CGNAT range";
    }
    // "This network", multicast and reserved space are no server's address.
    if a == 0 || a >= 224 {
        return "unknown network";
    }
    "public network"
}

fn ipv6_network(ip: [u8; 16]) -> &'static str {
    if ip[15] == 1 && ip[..15].iter().all(|b| *b == 0) {
        return "loopback";
    }
    // Unique local and link-local addresses.
    if (ip[0] & 0xfe) == 0xfc || (ip[0] == 0xfe && (ip[1] & 0xc0) == 0x80) {
        return "local network";
    }
    // The global unicast space.
    if (ip[0] & 0xe0) == 0x20 {
        return "public network";
    }
    "unknown network"
}

/// `AppDiagnostics.redactPath`: a local path cut to its last name behind
/// `…/`, so a message about a saved file doesn't show the folders above it.
/// None for an empty path.
pub fn redact_path(path: Option<&str>) -> Option<String> {
    let trimmed = crate::dart_str::trim(path?);
    if trimmed.is_empty() {
        return None;
    }
    match trimmed.rfind(['/', '\\']) {
        None => Some(trimmed.to_owned()),
        Some(slash) => {
            let name = &trimmed[slash + 1..];
            Some(if name.is_empty() {
                "…".to_owned()
            } else {
                format!("…/{name}")
            })
        }
    }
}
