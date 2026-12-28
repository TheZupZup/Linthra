//! Linthra pins its build toolchain in five files, the only place a version
//! number may live:
//!
//!   * `.flutter-version`: the Flutter SDK
//!   * `.java-version`: the JDK
//!   * `.rust-version`: Rust (Android builds, the Flatpak)
//!   * `android/gradle/wrapper/gradle-wrapper.properties`: Gradle
//!   * `android/settings.gradle`: AGP and the Kotlin plugin
//!
//! Workflows, scripts and docs either read those files or, where prose has to
//! name a version, name the *pinned* one. Before this, the Flutter version was
//! copied into seven workflows, two comments still advertised a three-years-old
//! AGP, Gradle and Kotlin, and the docs promised a JDK that CI does not
//! install. That drift is what breaks a reproducible F-Droid build.

use std::collections::{BTreeMap, BTreeSet};

use linthra_guardrails::{file, files_under, lines, regex, repo_path, Text};
use regex::Regex;

fn pin(name: &str) -> String {
    file(name).trim().to_owned()
}

fn gradle_pin() -> String {
    file("android/gradle/wrapper/gradle-wrapper.properties")
        .value(&regex(r"distributionUrl=.*?gradle-([0-9][0-9.]*)-"))
        .to_owned()
}

fn plugin_pin(id: &str) -> String {
    let id = regex::escape(id);
    file("android/settings.gradle")
        .value(&regex(&format!(r#"id\s+"{id}"\s+version\s+"([^"]+)""#)))
        .to_owned()
}

fn agp_pin() -> String {
    plugin_pin("com.android.application")
}

fn kotlin_pin() -> String {
    plugin_pin("org.jetbrains.kotlin.android")
}

fn workflows() -> Vec<Text> {
    files_under(".github/workflows", &[".yml", ".yaml"])
}

fn workflows_and_actions() -> Vec<Text> {
    let mut found = workflows();
    found.extend(files_under(".github/actions", &[".yml", ".yaml"]));
    found
}

// The pin files.

/// Not a range or a "+" wildcard: scripts/setup_flutter.sh, the F-Droid recipe
/// and .github/actions/setup-flutter read them verbatim, and F-Droid resolves
/// Gradle's offline.
#[test]
fn every_pin_is_one_bare_stable_version() {
    let exact = regex(r"^\d+\.\d+\.\d+$");
    for (tool, version) in [
        ("Flutter", pin(".flutter-version")),
        ("Rust", pin(".rust-version")),
        ("Gradle", gradle_pin()),
        ("AGP", agp_pin()),
        ("Kotlin", kotlin_pin()),
    ] {
        Text::new(tool, version).matches(&exact);
    }
    Text::new("the JDK", pin(".java-version")).matches(&regex(r"^\d+(\.\d+)*$"));
}

// Workflows read the pins instead of repeating them.

#[test]
fn no_workflow_names_the_flutter_version() {
    let version = pin(".flutter-version");
    for workflow in workflows() {
        workflow
            .because("use ./.github/actions/setup-flutter, which reads .flutter-version")
            .lacks(&version);
    }
}

/// The shared action is the one place that passes the input at all, and it
/// passes what it read.
#[test]
fn every_flutter_version_input_is_read_from_the_pin() {
    for action in files_under(".github/actions", &[".yml", ".yaml"]) {
        for value in action.values(&lines(r"^\s*flutter-version:\s*(.+)$")) {
            assert!(
                value.starts_with("${{"),
                "{} passes flutter-version: {value}",
                action.name()
            );
        }
    }
    file(".github/actions/setup-flutter/action.yml").has_all(&[
        ".flutter-version",
        "flutter-version: ${{ steps.pin.outputs.version }}",
    ]);
}

#[test]
fn every_workflow_that_runs_flutter_sets_it_up_from_the_pin() {
    let runs_flutter = regex(r"\bflutter\s+(pub|test|analyze|build|doctor)\b");
    for workflow in workflows() {
        if runs_flutter.is_match(&workflow) {
            workflow.has("uses: ./.github/actions/setup-flutter");
        }
    }
}

/// Otherwise its APK would ship without the Rust core, or with a different
/// rustc than F-Droid's.
#[test]
fn every_workflow_that_builds_an_android_app_sets_up_the_pinned_rust() {
    let builds_android = regex(r"\bflutter\s+build\s+(apk|appbundle)\b");
    for workflow in workflows() {
        if builds_android.is_match(&workflow) {
            workflow.has("uses: ./.github/actions/setup-rust-android");
        }
    }
}

#[test]
fn the_rust_action_installs_the_version_it_read() {
    file(".github/actions/setup-rust-android/action.yml")
        .has_all(&[".rust-version", "rustup toolchain install \"$version\""])
        .lacks(&pin(".rust-version"));
}

/// flatpak-flutter reads the toolchain's version from the rustup module's file
/// name in the template, so a bump that forgets it would leave the Flatpak on
/// the old compiler.
#[test]
fn the_flatpak_builds_the_rust_core_with_the_pinned_rust() {
    let pin = pin(".rust-version");
    for manifest in ["flatpak-flutter.yml", "io.github.thezupzup.linthra.yml"] {
        let manifest = file(&format!("flatpak/{manifest}"));
        let named: BTreeSet<&str> = manifest
            .values(&regex(r"rustup-([0-9][0-9.]*)\.json"))
            .into_iter()
            .collect();
        assert_eq!(named, BTreeSet::from([&*pin]), "{}", manifest.name());
    }
    assert!(
        repo_path(&format!("flatpak/generated/modules/rustup-{pin}.json")).exists(),
        "regenerate: ./scripts/regenerate_flatpak_sources.sh"
    );
}

#[test]
fn every_jdk_a_workflow_installs_is_the_pinned_one() {
    for workflow in workflows() {
        workflow
            .because("use `java-version-file: .java-version`")
            .never_matches(&lines(r"^\s*java-version:\s*.+$"));
        let setups = workflow.count("uses: actions/setup-java@");
        workflow.has_times("java-version-file: .java-version", setups);
    }
}

/// A cache restored into a release build would put whatever an earlier run left
/// in ~/.gradle into a signed APK, and the reproducible F-Droid build has none
/// to match. Only the throwaway PR builds may reuse it.
#[test]
fn only_the_pr_check_builds_cache_gradle() {
    let caches = lines(r"^\s+cache:\s*gradle\s*$");
    let cached: Vec<String> = workflows_and_actions()
        .iter()
        .filter(|text| caches.is_match(text))
        .map(|text| text.name().to_owned())
        .collect();
    assert_eq!(
        cached,
        [
            ".github/workflows/android-debug-apk.yml",
            ".github/workflows/github-sponsor-simulation-apk.yml",
        ]
    );
}

/// actions/checkout was on @v4 in eleven workflows and @v5 in the CI fixer; a
/// split like that makes "what does CI run" a per-file question.
#[test]
fn each_third_party_action_is_used_at_one_ref() {
    let uses = regex(r"uses:\s*([\w.-]+/[\w.-]+)@([\w.-]+)");
    let mut refs: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for text in workflows_and_actions() {
        for used in uses.captures_iter(&text) {
            refs.entry(used[1].to_owned())
                .or_default()
                .insert(used[2].to_owned());
        }
    }
    assert!(!refs.is_empty());
    refs.retain(|_, refs| refs.len() > 1);
    assert_eq!(refs, BTreeMap::new());
}

// Docs and comments cannot drift from the pins. Each rule is anchored on the
// tool's name, so package versions and other numbers nearby are left alone.

/// Versions a file may name because it describes *history*: dated notes and
/// audits keep naming the toolchain they were run against, and
/// dependency-updates.md names the Flutter 3.44.7 bump as its example of an
/// upgrade that needed application changes.
const HISTORICAL: [(&str, &str); 5] = [
    (
        "docs/distribution/f-droid/reproducibility-arm64.md",
        "3.27.4",
    ),
    (
        "docs/distribution/f-droid/reproducibility-arm64.md",
        "8.2.1",
    ),
    ("docs/distribution/f-droid/readiness.md", "3.27.4"),
    ("docs/audits/dependency-licenses.md", "3.27.4"),
    ("docs/development/dependency-updates.md", "3.44.7"),
];

/// Everything that could name a toolchain version, minus the release notes:
/// those record what shipped.
fn prose() -> Vec<Text> {
    let mut found = vec![file("README.md"), file("CONTRIBUTING.md")];
    for folder in ["docs", "scripts", ".github"] {
        found.extend(files_under(folder, &[".md", ".yml", ".yaml", ".sh"]));
    }
    found.retain(|text| !text.name().starts_with("docs/release-notes/"));
    found
}

/// Every version `pattern` finds is `pin`. A `3.44.x` is held to the numbers it
/// gives, so docs may name the stable line rather than the patch.
#[track_caller]
fn mentions_only(pattern: &Regex, pin: &str) {
    let marks = regex("[`*]");
    for text in prose() {
        // Without Markdown's emphasis, and with a table's bars as spaces, a
        // `| Kotlin Gradle plugin | **2.2.21** |` row reads like prose.
        let plain = marks.replace_all(&text, "").replace('|', " ");
        for mention in pattern.captures_iter(&plain) {
            let found = &mention[1];
            let named = match found.strip_suffix('x') {
                Some(line) => pin.starts_with(line),
                None => found == pin,
            };
            assert!(
                named || HISTORICAL.contains(&(text.name(), found)),
                "{} says {:?}, but it is pinned to {pin}. Update the text or, if it is \
                 about the past, add it to HISTORICAL in this file.",
                text.name(),
                mention[0].trim(),
            );
        }
    }
}

#[test]
fn every_flutter_version_mentioned_is_the_pinned_one() {
    mentions_only(
        &regex(r"(?i)\bflutter\s+(?:SDK\s+)?v?(\d+\.\d+\.(?:\d+|x))\b"),
        &pin(".flutter-version"),
    );
}

#[test]
fn every_gradle_version_mentioned_is_the_pinned_one() {
    mentions_only(
        &regex(r"(?i)\bgradle[\s-]+v?(\d+\.\d+(?:\.\d+)?)\b"),
        &gradle_pin(),
    );
}

#[test]
fn every_agp_version_mentioned_is_the_pinned_one() {
    mentions_only(
        &regex(r"(?i)\b(?:AGP|android\s+gradle\s+plugin)\s+v?(\d+\.\d+(?:\.\d+)?)\b"),
        &agp_pin(),
    );
}

#[test]
fn every_kotlin_version_mentioned_is_the_pinned_one() {
    mentions_only(
        &regex(r"(?i)\bkotlin(?:\s+gradle\s+plugin)?\s+v?(\d+\.\d+(?:\.\d+)?)\b"),
        &kotlin_pin(),
    );
}

#[test]
fn every_jdk_version_mentioned_is_the_pinned_one() {
    mentions_only(
        &regex(r"\b(?:JDK|Java)\s+\(?(\d+)\)?\b"),
        &pin(".java-version"),
    );
}
