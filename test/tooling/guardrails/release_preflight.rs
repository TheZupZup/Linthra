//! `scripts/release_preflight.sh`, which the GitHub release workflow runs
//! against every pushed tag (docs/distribution/release-process.md §3 step 9).
//! It has its own copy of the version encoding, in bash, which must agree with
//! `src/version.rs` forever.

use std::process::Command;

use linthra_guardrails::{file, repo_path, run, version, Outcome, TempDir};

fn preflight(args: &[&str]) -> Outcome {
    run(Command::new(repo_path("scripts/release_preflight.sh")).args(args))
}

fn pubspec(version: &str) -> String {
    format!("name: linthra\nversion: {version}\n")
}

/// Runs it against a repository on `pubspec_version`, whose app says
/// `app_version`; without one, the app isn't checked.
fn check(tag: &str, pubspec_version: &str, app_version: Option<&str>) -> Outcome {
    let temp = TempDir::new();
    let pubspec = temp.write("pubspec.yaml", &pubspec(pubspec_version));
    match app_version {
        None => preflight(&[tag, "--pubspec", &pubspec, "--no-app-info"]),
        Some(version) => {
            let app = temp.write(
                "app_info.dart",
                &super::prepare_release_bump::app_info(version),
            );
            preflight(&[tag, "--pubspec", &pubspec, "--app-info", &app])
        }
    }
}

#[test]
fn it_encodes_a_tag_as_the_reference_does() {
    for tag in super::prepare_release_bump::TAGS {
        let expected = version::from_tag(tag).expect(tag);
        // The files match the tag, so only the encoding is under test.
        let outcome = check(
            tag,
            &format!("{}+{}", expected.name, expected.code),
            Some(&expected.name),
        );
        outcome.succeeds();
        outcome.stdout.has_all(&[
            &format!("LINTHRA_VERSION_NAME={}\n", expected.name),
            &format!("LINTHRA_VERSION_CODE={}\n", expected.code),
            &format!("OK: {tag} matches pubspec.yaml version"),
        ]);
    }
}

/// v0.1.0-alpha.35 was once pushed while pubspec.yaml still read alpha.34.
#[test]
fn a_pubspec_behind_the_tag_fails_and_says_how_to_fix_it() {
    let outcome = check("v0.1.0-alpha.35", "0.1.0-alpha.34+100034", None);
    outcome.fails();
    outcome.stderr.has_all(&[
        "Release tag v0.1.0-alpha.35 expects pubspec.yaml version 0.1.0-alpha.35+100035",
        "Actual pubspec.yaml version is 0.1.0-alpha.34+100034",
        "Do not move this tag.",
        "Bump pubspec.yaml in a PR, merge it, then create the next release tag from main.",
    ]);
}

#[test]
fn a_malformed_tag_fails_with_an_example_of_a_good_one() {
    let outcome = check("v1.2", "0.1.0-alpha.36+100036", None);
    outcome.fails();
    outcome
        .stderr
        .has_all(&["Malformed release tag \"v1.2\"", "v0.1.0-alpha.36"]);
}

#[test]
fn a_field_out_of_range_is_refused_as_the_reference_refuses_it() {
    for (tag, field) in [
        ("v0.100.0", "Minor version 100"),
        ("v0.1.100", "Patch version 100"),
        ("v0.1.0-alpha.300", "Pre-release number 300"),
    ] {
        let outcome = check(tag, "0.1.0-alpha.36+100036", None);
        outcome.fails();
        outcome.stderr.has(field);
        assert!(version::from_tag(tag).is_err(), "{tag}");
    }
}

/// Before anything is built, so a tag never ships another version's code.
#[test]
fn a_tag_build_runs_it_before_it_builds() {
    file(".github/workflows/android-release-build.yml")
        .without_comments()
        .has_in_order(&[
            "scripts/release_preflight.sh \"$TARGET_TAG\"",
            "flutter build apk --release",
        ]);
}

#[test]
fn an_app_behind_the_tag_fails_even_if_pubspec_matches() {
    let outcome = check(
        "v0.1.0-alpha.36",
        "0.1.0-alpha.36+100036",
        Some("0.1.0-alpha.35"),
    );
    outcome.fails();
    outcome.stderr.has_all(&[
        "AppInfo._devVersionName = 0.1.0-alpha.36",
        "Actual AppInfo._devVersionName is 0.1.0-alpha.35",
    ]);
}

#[test]
fn no_app_info_skips_the_app() {
    check("v0.1.0-alpha.36", "0.1.0-alpha.36+100036", None).succeeds();
}

#[test]
fn a_missing_tag_is_refused_with_the_usage() {
    let outcome = preflight(&[]);
    outcome.fails();
    outcome.stderr.has_all(&["missing tag argument", "Usage:"]);
}

#[test]
fn help_prints_the_usage() {
    let outcome = preflight(&["--help"]);
    outcome.succeeds();
    outcome
        .stdout
        .has_all(&["Usage:", "--pubspec", "--app-info"]);
}
