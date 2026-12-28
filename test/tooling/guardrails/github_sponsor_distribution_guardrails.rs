use linthra_guardrails::{file, repo_path, Text};

const CLIENT_ID: &str = "--dart-define=LINTHRA_GITHUB_OAUTH_CLIENT_ID=";

/// The builds everyone gets.
fn canonical() -> Text {
    file(".github/workflows/android-release-build.yml")
}

fn simulation() -> Text {
    file(".github/workflows/github-sponsor-simulation-apk.yml")
}

#[test]
fn there_is_no_separate_sponsor_apk_build_any_more() {
    assert!(!repo_path(".github/workflows/github-sponsor-apk.yml").exists());
    canonical().lacks_all(&[
        "github-sponsor-apk",
        "build-sponsor",
        "LINTHRA_DISTRIBUTION=github",
    ]);
}

#[test]
fn release_assets_never_receive_the_simulation_flag() {
    canonical().lacks("LINTHRA_GITHUB_SPONSOR_SIMULATION=");
}

#[test]
fn the_universal_apk_and_the_aab_carry_the_public_client_id() {
    let canonical = canonical();
    canonical
        .step("Build release APK (universal)")
        .has(CLIENT_ID);
    canonical.step("Build release AAB").has(CLIENT_ID);
}

#[test]
fn the_per_abi_apks_stay_what_fdroid_rebuilds() {
    canonical()
        .step("Build per-ABI release APKs (isolated, matching F-Droid)")
        .because("they are F-Droid's reproducible references: no define may change them")
        .lacks("--dart-define");
}

#[test]
fn the_client_id_is_never_a_secret() {
    canonical()
        .lacks("secrets.LINTHRA_GITHUB")
        .has("${{ vars.LINTHRA_GITHUB_OAUTH_CLIENT_ID }}");
}

#[test]
fn the_simulation_exercises_both_locked_and_unlocked_states() {
    simulation().has_all(&[
        "- locked",
        "- unlocked",
        "--dart-define=LINTHRA_GITHUB_SPONSOR_SIMULATION=${{ matrix.state }}",
    ]);
}

#[test]
fn the_simulation_apk_is_deleted_and_never_uploaded_or_released() {
    simulation()
        .has_all(&["rm -f \"$apk\"", "test ! -f \"$apk\""])
        .lacks_all(&["actions/upload-artifact", "gh release", "release upload"]);
}
