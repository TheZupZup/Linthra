//! Guardrails for the automatic Dart and Flutter package updater (#362).
//!
//! It may do exactly one thing: re-resolve the dependency graph with the pinned
//! Flutter SDK and rewrite `pubspec.lock`. Everything else about it is a safety
//! boundary, and those boundaries are its whole value:
//!
//!   * it resolves with the SDK from `.flutter-version`, because the
//!     reproducible F-Droid build resolves from the committed lockfile;
//!   * it never edits the constraints in `pubspec.yaml`, so no direct
//!     dependency can cross a major version;
//!   * it never touches code, tests, versions, store files, signing material or
//!     licenses;
//!   * it never merges, and the PR it opens runs the normal CI;
//!   * the Flutter CI fixer leaves its branches alone, so an update that needs
//!     application changes stays red for a human.

use std::collections::BTreeSet;
use std::path::PathBuf;

use linthra_guardrails::{bash, file, regex, Outcome, Text};
use serde_json::Value;

/// Files no automatic update may touch, whatever it updates: one per rule the
/// issue spells out. Widening an allowlist names the protection it removed.
pub const NEVER_UPDATED: [&str; 12] = [
    // Dependency constraints, which would allow a major upgrade.
    "pubspec.yaml",
    // Code, and the version it shows.
    "lib/main.dart",
    "lib/core/app_info.dart",
    "test/core/app_info_version_test.dart",
    // The stores' files and the release notes.
    "metadata/io.github.thezupzup.linthra.yml",
    "fastlane/metadata/android/en-US/changelogs/201999.txt",
    "docs/release-notes/v0.2.1.md",
    // Signing.
    "android/key.properties",
    "android/app/linthra-release.jks",
    "LICENSE",
    // CI, and the guard itself.
    ".github/workflows/ci.yml",
    "scripts/check_dependency_update_files.sh",
];

/// What the guard says of an update of this kind that changes these files.
pub fn file_guard(kind: &str, paths: &[&str]) -> Outcome {
    let mut args = vec!["--kind", kind];
    args.extend(paths);
    bash("scripts/check_dependency_update_files.sh", &args)
}

/// The guard accepts `own`, and refuses it with any of `others`, naming the one
/// that is in the way.
#[track_caller]
pub fn may_only_change(kind: &str, own: &str, others: &[&str]) {
    file_guard(kind, &[own]).succeeds();
    file_guard(kind, &[]).succeeds();
    for path in others {
        let outcome = file_guard(kind, &[own, path]);
        outcome.fails();
        outcome.stderr.has(path);
    }
}

/// Dart's record of the resolved packages, written by `flutter pub get`.
#[track_caller]
pub fn package_config() -> Value {
    let config = file(".dart_tool/package_config.json");
    serde_json::from_str(&config).expect("a JSON file")
}

fn updater() -> Text {
    file("scripts/update_dart_dependencies.sh")
}

fn workflow() -> Text {
    file(".github/workflows/dart-dependency-updates.yml")
}

fn ci() -> Text {
    file(".github/workflows/ci.yml")
}

fn fixer() -> Text {
    file(".github/workflows/flutter-ci-fixer.yml")
}

#[test]
fn it_may_only_change_the_lockfile() {
    may_only_change("dart-packages", "pubspec.lock", &NEVER_UPDATED);
    may_only_change("dart-packages", "pubspec.lock", &[".flutter-version"]);
}

/// The other updaters' kinds must not have loosened what the guard does when
/// it is given none.
#[test]
fn the_guard_defaults_to_the_lockfile_and_refuses_a_kind_it_does_not_know() {
    let guard = |paths: &[&str]| bash("scripts/check_dependency_update_files.sh", paths);
    guard(&["pubspec.lock"]).succeeds();
    guard(&[]).succeeds();
    for path in [".flutter-version", "lib/main.dart", "pubspec.yaml"] {
        guard(&["pubspec.lock", path]).fails();
    }

    let unknown = file_guard("anything-goes", &["lib/main.dart"]);
    unknown.fails();
    unknown.stderr.has("unknown --kind");
}

// How it resolves.

/// `--major-versions` and `--tighten` rewrite pubspec.yaml. The first has no
/// negated form, so "upgrade but not majors" is plain `pub upgrade`.
#[test]
fn it_upgrades_inside_the_existing_constraints() {
    updater().has("flutter pub upgrade");
    updater()
        .without_comments()
        .lacks_all(&["--major-versions", "--tighten"]);
}

/// A lockfile resolved with a different SDK breaks the F-Droid build.
#[test]
fn it_refuses_to_resolve_with_an_sdk_other_than_the_pinned_one() {
    updater().has_all(&[
        ".flutter-version",
        "if [ \"$actual\" != \"$required\" ]; then",
    ]);
}

#[test]
fn it_checks_its_own_result_and_blast_radius() {
    updater().has_all(&[
        "flutter pub get --enforce-lockfile",
        "check_dependency_update_files.sh",
    ]);
}

/// It only prepares and validates the lockfile; publishing is the workflow's.
#[test]
fn it_commits_nothing_itself() {
    updater().lacks_all(&["git commit", "git push", "gh pr create"]);
}

// The workflow.

#[test]
fn it_runs_on_a_schedule_and_by_hand_with_the_shared_script_and_the_pinned_sdk() {
    workflow().has_all(&[
        "schedule:",
        "cron:",
        "workflow_dispatch:",
        "./scripts/update_dart_dependencies.sh",
        "uses: ./.github/actions/setup-flutter",
    ]);
}

/// A PR made with GITHUB_TOKEN does not trigger workflows, and an update PR
/// that runs no checks is a broken updater.
#[test]
fn it_publishes_with_a_dedicated_token_so_the_pr_runs_normal_ci() {
    workflow()
        .has_all(&[
            "permissions:\n  contents: read",
            "secrets.DEPENDENCY_UPDATE_TOKEN",
        ])
        .lacks("GH_TOKEN: ${{ github.token }}");
}

#[test]
fn it_reuses_one_draft_pr_against_main() {
    workflow().has_all(&[
        "gh pr create",
        "--draft",
        "--base main",
        "UPDATE_BRANCH: deps/dart-packages",
        "--state open --json number",
    ]);
}

#[test]
fn it_refuses_to_force_push_over_commits_it_did_not_write() {
    workflow().has_all(&["--force-with-lease", "foreign="]);
}

#[test]
fn it_never_merges_anything() {
    workflow().lacks_all(&["gh pr merge", "--auto", "--admin", "--squash", "--rebase"]);
}

/// The red PR is the deliverable when an update needs application changes, so
/// the format, the analyzer and the tests are reported, not gated on.
#[test]
fn a_failing_check_does_not_block_the_pr_from_opening() {
    workflow().has_times("continue-on-error: true", 3);
}

// The boundary is checked again on the PR itself, with the same script.

#[test]
fn ci_guards_the_update_prs_and_runs_on_every_pr() {
    ci().has_all(&[
        "startsWith(github.head_ref, 'deps/')",
        "./scripts/check_dependency_update_files.sh --kind dart-packages",
        "pull_request:",
    ])
    .lacks("pull_request:\n    branches");
}

/// An update that breaks CI must stay broken: the red is the signal. The skip
/// is before any repair is generated, and again where a commit is pushed.
#[test]
fn the_ci_fixer_leaves_every_updaters_branches_alone() {
    for prefix in ["dependabot/", "deps/", "toolchain/"] {
        fixer().has_all(&[
            &format!("\"$head_branch\" == {prefix}*"),
            &format!("!startsWith(needs.fix.outputs.target_branch, '{prefix}')"),
        ]);
    }
}

/// Whatever branch it works on, it must never repair CI by moving a build
/// tool's version.
#[test]
fn the_ci_fixer_may_not_touch_a_toolchain_pin_in_any_pr() {
    fixer().has_all(&[
        r"\.flutter-version$",
        r"\.java-version$",
        r"android/settings\.gradle$",
        r"android/gradle/wrapper/gradle-wrapper\.properties$",
    ]);
}

// Native code a package brings along is a reviewed decision (#681). See
// docs/development/dependency-updates.md, "Held back on purpose".

/// An FFI plugin's native code is built into the Linux bundle by CMake, with
/// whatever the build machine happens to have: jni's, for one, links the host's
/// JVM wherever a JDK is installed, which CI runners have and the Flatpak
/// builder does not. A PR that brings one in names it here, after deciding what
/// the desktop build and the Flatpak do with it.
#[test]
fn no_linux_ffi_plugin_comes_in_unreviewed() {
    const REVIEWED: [&str; 0] = [];

    let cmake = file("linux/flutter/generated_plugins.cmake");
    let plugins = cmake.value(&regex(r"list\(APPEND FLUTTER_FFI_PLUGIN_LIST([^)]*)\)"));
    assert_eq!(plugins.split_whitespace().collect::<Vec<_>>(), REVIEWED);
}

/// A package's `hook/build.dart` runs on every build and may fetch or compile
/// native code of its own: sqlite3 3.x downloads a precompiled SQLite from
/// GitHub unless told otherwise. The Flatpak builds with the network off and
/// F-Droid from source, and a lockfile refresh that brings a hook in changes
/// nothing but pubspec.lock. So it fails here, and a PR that brings one in
/// names it here, after deciding what the builds do with it.
#[test]
fn no_native_build_hook_comes_in_unreviewed() {
    let reviewed = BTreeSet::from([
        // path_provider_foundation's Objective-C runtime: it builds only for
        // iOS and macOS, and returns at once for Android and Linux.
        "objective_c",
        // Linthra's own: compiles native/linthra_core with `cargo --locked`,
        // the crates Cargo.lock pins. The Flatpak gets them from its pinned
        // sources (flatpak/generated/sources/cargo.json).
        "linthra",
    ]);

    let config = package_config();
    let packages = config["packages"].as_array().expect("its packages");
    assert!(!packages.is_empty());
    let hooked: BTreeSet<&str> = packages
        .iter()
        .filter(|package| {
            let root = package["rootUri"].as_str().expect("a root");
            // A file:// URI, or a path relative to the file it is in.
            let folder = match root.strip_prefix("file://") {
                Some(path) => PathBuf::from(path),
                None => linthra_guardrails::repo_path(".dart_tool").join(root),
            };
            assert!(folder.is_dir(), "{} is not there", folder.display());
            folder.join("hook/build.dart").exists()
        })
        .map(|package| package["name"].as_str().expect("a name"))
        .collect();
    assert!(hooked.contains("linthra"), "the scan finds the app's own");
    assert_eq!(hooked.difference(&reviewed).count(), 0, "{hooked:?}");
}

/// Dependabot resolves with its own Dart SDK and installs no Flutter, and every
/// pub strategy it offers rewrites the constraints in pubspec.yaml.
#[test]
fn pub_is_not_left_to_dependabot() {
    file(".github/dependabot.yml").lacks("package-ecosystem: \"pub\"");
}
