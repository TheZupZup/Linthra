//! Pins the Android 17 (API 37) build contract: what Linthra targets, the
//! toolchain that can build it, and the permissions it declares for it.
//!
//! These read the source files. The built APK and AAB are checked in CI by
//! scripts/check_android_target_sdk.sh.

use std::collections::BTreeSet;

use linthra_guardrails::{file, lines, regex, Text};

fn app_gradle() -> Text {
    file("android/app/build.gradle")
}

fn manifest() -> Text {
    file("android/app/src/main/AndroidManifest.xml")
}

/// The pinned Flutter still defaults both to 36, which is what kept the build
/// on API 36 while it read flutter.targetSdkVersion.
#[test]
fn target_and_compile_sdk_are_api_37_and_not_inherited() {
    app_gradle()
        .matches(&lines(r"^\s*compileSdk = 37$"))
        .matches(&lines(r"^\s*targetSdk = 37$"))
        .lacks("flutter.targetSdkVersion")
        .lacks("flutter.compileSdkVersion");
}

#[test]
fn min_sdk_is_untouched_so_no_device_is_dropped() {
    app_gradle().has("minSdk = flutter.minSdkVersion");
}

#[test]
fn the_android_gradle_plugin_can_build_api_37() {
    let settings = file("android/settings.gradle");
    let agp = settings.value(&regex(
        r#"id\s+"com\.android\.application"\s+version\s+"([^"]+)""#,
    ));
    let version: Vec<u32> = agp
        .split('.')
        .map(|part| part.parse().expect("a number"))
        .collect();
    assert!(
        version >= vec![9, 1, 1],
        "AGP {agp} predates API 37 support (9.1.1)"
    );
}

#[test]
fn the_agp_9_opt_outs_flutter_needs_are_set_explicitly() {
    file("android/gradle.properties")
        .matches(&lines(r"^android\.newDsl=false$"))
        .matches(&lines(r"^android\.builtInKotlin=false$"));
}

/// AGP 9 checks each library module against what its AndroidX dependencies
/// need; bonsoir_android 5.x still compiles against 33.
#[test]
fn plugins_pinned_to_an_older_compile_sdk_are_raised_to_the_apps() {
    file("android/build.gradle").has_all(&[
        "sub.plugins.withId(\"com.android.library\")",
        "androidComponents.finalizeDsl",
        "rootProject.project(\":app\").android.compileSdk",
    ]);
}

/// Kotlin's Gradle plugin rejects kotlinOptions from 2.3 on.
#[test]
fn the_kotlin_options_use_compiler_options() {
    app_gradle()
        .has("compilerOptions")
        .never_matches(&regex(r"kotlinOptions\s*\{"));
}

#[test]
fn the_declared_permissions_are_exactly_the_reviewed_set() {
    let manifest = manifest();
    let declared: BTreeSet<&str> = manifest
        .values(&regex(
            r#"<uses-permission\s+android:name="android\.permission\.([A-Z_]+)""#,
        ))
        .into_iter()
        .collect();
    assert_eq!(
        declared,
        BTreeSet::from([
            "FOREGROUND_SERVICE",
            "FOREGROUND_SERVICE_MEDIA_PLAYBACK",
            "WAKE_LOCK",
            "POST_NOTIFICATIONS",
            "READ_MEDIA_AUDIO",
            "READ_EXTERNAL_STORAGE",
            "INTERNET",
            "ACCESS_NETWORK_STATE",
            "ACCESS_LOCAL_NETWORK",
            "CHANGE_WIFI_MULTICAST_STATE",
        ])
    );
}

/// Background audio needs a foreground service, not alarms or battery
/// exemptions; local servers need ACCESS_LOCAL_NETWORK, not location or the
/// broader Wi-Fi scanning permission.
#[test]
fn no_permission_is_a_shortcut_around_android_17s_rules() {
    for shortcut in [
        "SCHEDULE_EXACT_ALARM",
        "USE_EXACT_ALARM",
        "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
        "SYSTEM_ALERT_WINDOW",
        "ACCESS_FINE_LOCATION",
        "ACCESS_COARSE_LOCATION",
        "ACCESS_BACKGROUND_LOCATION",
        "NEARBY_WIFI_DEVICES",
        "MANAGE_EXTERNAL_STORAGE",
        "QUERY_ALL_PACKAGES",
        "FOREGROUND_SERVICE_SPECIAL_USE",
    ] {
        manifest().lacks(&format!("android.permission.{shortcut}"));
    }
}

#[test]
fn the_playback_service_stays_a_media_playback_foreground_service() {
    manifest().matches(&regex(concat!(
        r#"android:name="com\.ryanheise\.audioservice\.AudioService"\s+"#,
        r#"android:foregroundServiceType="mediaPlayback""#,
    )));
}

const KOTLIN: &str = "android/app/src/main/kotlin/io/github/thezupzup/linthra";

fn network_permission() -> Text {
    file(&format!("{KOTLIN}/LocalNetworkPermissionChannel.kt"))
}

#[test]
fn the_local_network_permission_only_applies_on_android_17_for_an_app_targeting_it() {
    network_permission().has_all(&[
        "Build.VERSION.SDK_INT >= ANDROID_17",
        "targetSdkVersion >= ANDROID_17",
        "private const val ANDROID_17 = 37",
        "\"android.permission.ACCESS_LOCAL_NETWORK\"",
    ]);
}

#[test]
fn the_local_network_permission_is_asked_for_only_when_the_app_asks() {
    let channel = network_permission();
    let configure = channel.value(&regex(r"(?s)(fun configure\(.*?\n    \})"));
    Text::new("setting the channel up", configure).lacks("requestPermissions");
    channel.has_times("requestPermissions", 1);
    file(&format!("{KOTLIN}/MainActivity.kt")).has_all(&[
        "localNetworkPermissionChannel.configure(",
        "localNetworkPermissionChannel.onRequestPermissionsResult(",
    ]);
}
