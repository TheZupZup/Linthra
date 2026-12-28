//! The version `pubspec.yaml` declares is the one its tag stands for, and
//! F-Droid has something to say about it.
//!
//! `pubspec.yaml` is the single source of truth for a release's version (see
//! docs/distribution/release-process.md §1). F-Droid names each changelog by
//! its Android `versionCode` and shows it as the release's "What's New".
//! `scripts/prepare_release_bump.py` always keeps both right, so only a
//! hand-edited bump can get here without them.

use linthra_guardrails::{file, lines, version};

/// What `pubspec.yaml` declares: `<versionName>+<versionCode>`.
pub fn pubspec_version() -> version::Version {
    let pubspec = file("pubspec.yaml");
    let declared = pubspec.value(&lines(r"^version:\s*(\S+)"));
    let (name, code) = declared
        .split_once('+')
        .unwrap_or_else(|| panic!("{declared} must be <versionName>+<versionCode>"));
    version::Version {
        name: name.to_owned(),
        code: code.parse().expect("an integer versionCode"),
    }
}

/// So the tag, `pubspec.yaml` and F-Droid's build, which reads it, agree.
#[test]
fn the_version_code_is_the_one_the_version_name_encodes_to() {
    let declared = pubspec_version();
    assert_eq!(version::from_tag(&declared.name), Ok(declared));
}

#[test]
fn a_fastlane_changelog_exists_for_the_current_version_code() {
    let code = pubspec_version().code;
    let changelog = file(&format!(
        "fastlane/metadata/android/en-US/changelogs/{code}.txt"
    ));
    assert_ne!(
        changelog.trim(),
        "",
        "F-Droid shows it as the release's \"What's New\": add a short, factual note"
    );
}
