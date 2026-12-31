//! The Android Automotive build: what makes a car accept it, and what keeps it
//! from changing the phone's build.

use linthra_guardrails::{file, regex, Text};

const OVERLAY: &str = "android/app/src/automotive";

fn manifest() -> Text {
    file(&format!("{OVERLAY}/AndroidManifest.xml"))
}

/// A flavor that is always there makes `flutter build apk` fail without one,
/// and moves every output: F-Droid's recipe builds without a flavor.
#[test]
fn only_the_car_build_has_a_flavor() {
    let gradle = file("android/app/build.gradle");
    gradle
        .has("FLUTTER_APP_FLAVOR=automotive")
        .has_times("flavorDimensions", 1)
        .has_times("productFlavors", 1)
        .has_in_order(&["if (isAutomotive) {", "flavorDimensions", "productFlavors"])
        .matches(&regex(
            r"if \(isAutomotive\) \{\s+(//[^\n]*\s+)*automotiveImplementation",
        ));
    file("metadata/io.github.thezupzup.linthra.yml")
        .lacks("--flavor")
        .lacks("automotive");
}

#[test]
fn only_a_car_can_install_it_whatever_its_screen() {
    manifest()
        .matches(&regex(
            r#""android\.hardware\.type\.automotive"\s+android:required="true""#,
        ))
        .matches(&regex(
            r#""android\.hardware\.screen\.portrait"\s+android:required="false""#,
        ))
        .matches(&regex(
            r#""android\.hardware\.screen\.landscape"\s+android:required="false""#,
        ));
}

/// Google Play turns down a media app with a launcher entry, and one that
/// claims its own screens are safe to use while driving.
#[test]
fn it_draws_nothing_while_driving_and_has_no_launcher_entry() {
    manifest()
        .has("android.intent.action.APPLICATION_PREFERENCES")
        .lacks("android.intent.category.LAUNCHER")
        .lacks("distractionOptimized");
    let phone = file("android/app/src/main/AndroidManifest.xml");
    for name in phone.values(&regex(r#"<activity(?:-alias)?\s+android:name="([^"]+)""#)) {
        manifest()
            .because("the car build has to remove the phone's activities")
            .matches(&regex(&format!(
                r#"android:name="{}"\s+tools:node="remove""#,
                regex::escape(name)
            )));
    }
}

/// The phone's own declaration, for Android Auto, stays where it was.
#[test]
fn it_is_declared_to_the_car_and_the_phone_to_android_auto() {
    manifest()
        .has("android:name=\"com.android.automotive\"")
        .matches(&regex(
            r#""com\.google\.android\.gms\.car\.application"\s+tools:node="remove""#,
        ));
    file("android/app/src/main/AndroidManifest.xml")
        .has("com.google.android.gms.car.application")
        .lacks("android.hardware.type.automotive");
}

/// The sign-in button is put on the session through two private fields. R8
/// renames whatever its rules don't name.
#[test]
fn r8_keeps_the_fields_the_sign_in_button_needs() {
    let rules = file("android/app/proguard-rules-automotive.pro");
    let kotlin = file(&format!(
        "{OVERLAY}/kotlin/io/github/thezupzup/linthra/SignInAction.kt"
    ));
    let fields = kotlin.values(&regex(r#"getDeclaredField\("(\w+)"\)"#));
    assert_eq!(fields, ["instance", "mediaSession"]);
    for field in fields {
        rules.matches(&regex(&format!(r"\s{field};")));
    }
}

#[test]
fn every_pull_request_that_touches_the_app_builds_and_drives_it() {
    let workflow = file(".github/workflows/android-automotive.yml");
    workflow
        .has_all(&[
            "pull_request:",
            "\"android/**\"",
            "\"lib/**\"",
            "\"native/linthra_core/**\"",
        ])
        .lacks("continue-on-error")
        .lacks("secrets.");
    workflow
        .job("bundle")
        .has("flutter build appbundle --release --flavor automotive")
        .has("--baseline android/manifest-baseline-automotive.txt");
    workflow
        .job("emulator")
        .has("target: android-automotive")
        .has("car_smoke");
}

/// The maintainer uploads it by hand: the Play workflow and the GitHub Release
/// only take the phone's files.
#[test]
fn a_release_makes_the_car_bundle_without_publishing_it() {
    let release = file(".github/workflows/android-release-build.yml");
    release
        .step("Build the Android Automotive AAB")
        .has("--flavor automotive")
        .has("dist-automotive/");
    release
        .step("Attach to GitHub Release")
        .has("! -name '*-automotive.aab'");
    file(".github/workflows/google-play-closed-testing.yml").lacks("automotive");
}
