//! Pins the release plumbing F-Droid depends on, so an innocent-looking edit to
//! a workflow, the Gradle config, `.gitignore` or the F-Droid metadata can't
//! silently break its build or the binaries it references (see
//! docs/distribution/release-process.md and
//! docs/distribution/f-droid/build-recipe.md).

use std::collections::{BTreeMap, BTreeSet};
use std::process::Command;

use linthra_guardrails::{file, lines, regex, repo_path, run, version, Text};

use super::release_metadata::pubspec_version;

/// The three ABIs F-Droid builds per release, in rank order. The Gradle
/// override, the release's asset names and the F-Droid metadata must all agree
/// on it.
const ABI_RANKS: [(&str, u64); 3] = [("armeabi-v7a", 1), ("arm64-v8a", 2), ("x86_64", 3)];

fn abis() -> BTreeSet<&'static str> {
    ABI_RANKS.iter().map(|(abi, _)| *abi).collect()
}

fn metadata() -> Text {
    file("metadata/io.github.thezupzup.linthra.yml")
}

fn workflow() -> Text {
    file(".github/workflows/android-release-build.yml")
}

fn build_gradle() -> Text {
    file("android/app/build.gradle")
}

fn current_version() -> version::Version {
    let metadata = metadata();
    let name = metadata.value(&lines(r"^CurrentVersion:\s*(\S+)"));
    version::from_tag(name).expect("a version F-Droid was given")
}

// The versionCode. Android and F-Droid need one that never goes backwards.

#[test]
fn pubspec_is_not_behind_the_last_release_fdroid_knows() {
    let ours = pubspec_version();
    let theirs = current_version();
    assert!(
        ours.code >= theirs.code,
        "{ours:?} is behind {theirs:?}, so a release built from it would be rejected"
    );
}

#[test]
fn each_builds_code_is_ten_times_its_versions_plus_its_abis_rank() {
    let metadata = metadata();
    // versionName is the first key of each list item, so it carries the dash.
    let names = metadata.values(&lines(r"^\s*-?\s*versionName:\s*(\S+)"));
    let codes = metadata.values(&lines(r"^\s+versionCode:\s*(\d+)"));
    let outputs = metadata.values(&lines(
        r"^\s+output:\s*\S*app-([A-Za-z0-9_-]+)-release\.apk",
    ));
    let binaries = metadata.values(&lines(
        r"^\s+binary:\s*\S*linthra-v%v-([A-Za-z0-9_-]+)-release-signed\.apk",
    ));
    assert_eq!(names.len(), codes.len(), "each build has one versionCode");
    assert_eq!(names.len(), outputs.len(), "each build has one output");
    assert_eq!(outputs, binaries, "output and binary name the same ABIs");

    let ranks = BTreeMap::from(ABI_RANKS);
    for ((name, code), abi) in names.iter().zip(&codes).zip(&outputs) {
        let base = version::from_tag(name).expect(name).code;
        assert_eq!(code.parse(), Ok(base * 10 + ranks[abi]), "{name} for {abi}");
    }
    assert_eq!(outputs.into_iter().collect::<BTreeSet<_>>(), abis());
}

#[test]
fn the_current_version_code_is_the_highest_of_its_builds() {
    let metadata = metadata();
    let code = metadata.value(&lines(r"^CurrentVersionCode:\s*(\d+)"));
    assert_eq!(code.parse(), Ok(current_version().code * 10 + 3));
}

#[test]
fn gradle_and_fdroid_use_the_same_ranks() {
    let gradle = build_gradle();
    let table = gradle.value(&regex(r"fdroidAbiCodes\s*=\s*(\[[^\]]*\])"));
    let ranks: Vec<(String, u64)> = regex(r#""([\w-]+)":\s*(\d+)"#)
        .captures_iter(table)
        .map(|entry| (entry[1].to_owned(), entry[2].parse().expect("a rank")))
        .collect();
    assert_eq!(ranks, ABI_RANKS.map(|(abi, rank)| (abi.to_owned(), rank)));
    gradle.has("variant.versionCode * 10 + abiCode");

    let metadata = metadata();
    let operations: BTreeSet<&str> = metadata
        .values(&regex(r"%c\s*\*\s*10\s*\+\s*(\d+)"))
        .into_iter()
        .collect();
    assert_eq!(operations, BTreeSet::from(["1", "2", "3"]));
}

// The names of the release's files. F-Droid downloads the upstream-signed APK
// from each build's `binary:`, where `v%v` is the release's tag, so a rename on
// either side breaks its build.

#[test]
fn every_binary_url_has_the_shape_fdroid_downloads() {
    let metadata = metadata();
    let urls = metadata.values(&lines(r"^\s*binary:\s*(\S+)"));
    assert!(!urls.is_empty());
    let shape = regex(
        r"^https://github\.com/[^/]+/[^/]+/releases/download/v%v/linthra-v%v-([A-Za-z0-9_-]+)-release-signed\.apk$",
    );
    let found: BTreeSet<String> = urls
        .iter()
        .map(|url| Text::new("a binary: URL", *url).value(&shape).to_owned())
        .collect();
    assert_eq!(found, abis().into_iter().map(str::to_owned).collect());
}

#[test]
fn the_release_workflow_gives_its_files_those_names() {
    let every_abi = ABI_RANKS.map(|(abi, _)| abi).join(" ");
    workflow()
        // The universal APK and the AAB: linthra-<tag>-release-signed.
        .matches(&regex(r"linthra-\$\{[A-Za-z_]+\}-release-signed"))
        // The per-ABI APKs: linthra-<tag>-<abi>-release-signed.
        .matches(&regex(
            r"linthra-\$\{[A-Za-z_]+\}-\$\{[A-Za-z_]+\}-release-signed",
        ))
        .has(&every_abi);
}

// pubspec.lock stays tracked, so F-Droid resolves the exact pinned versions.

#[test]
fn no_ignore_rule_matches_the_lockfile() {
    for path in [".gitignore", "android/.gitignore"] {
        for line in file(path).lines() {
            let rule = line.trim().trim_end_matches('/');
            assert!(
                ![
                    "pubspec.lock",
                    "/pubspec.lock",
                    "*.lock",
                    "/*.lock",
                    "**/pubspec.lock"
                ]
                .contains(&rule),
                "{path} ignores pubspec.lock with {line:?}"
            );
        }
    }
}

#[test]
fn the_lockfile_is_there_and_git_tracks_it() {
    assert_ne!(&*file("pubspec.lock"), "");

    let git = |args: &[&str]| run(Command::new("git").args(args));
    if git(&["rev-parse", "--is-inside-work-tree"]).code != Some(0) {
        // A source archive: the rule above still guards it.
        return;
    }
    git(&["ls-files", "--error-unmatch", "pubspec.lock"]).succeeds();
    // It exits with 0 for a path that is ignored, 1 for one that is not.
    git(&["check-ignore", "pubspec.lock"]).exits(1);
}

// The entries fdroiddata's update bot copies for each new version, the last
// three, must build liblinthra_core.so the way the signed release does
// (docs/distribution/f-droid/rust.md). A build without it never matches the
// signed APK.

fn template() -> Vec<Text> {
    let metadata = metadata();
    let entries: Vec<&str> = metadata.split("\n  - versionName: ").collect();
    entries[entries.len() - 3..]
        .iter()
        .map(|entry| {
            let platform = regex(r#"--target-platform="([^"]+)""#)
                .captures(entry)
                .expect("a target platform");
            Text::new(platform[1].to_owned(), *entry)
        })
        .collect()
}

#[test]
fn each_entry_installs_the_pinned_rust_for_its_own_abi() {
    for entry in template() {
        let target = match entry.name() {
            "android-arm" => "armv7-linux-androideabi",
            "android-arm64" => "aarch64-linux-android",
            "android-x64" => "x86_64-linux-android",
            other => panic!("no Rust target for {other}"),
        };
        entry
            .has_all(&[
                "- rustup@",
                "rustVersion=$(cat .rust-version)",
                "source $HOME/.cargo/env",
            ])
            .matches(&regex(&format!(
                r"rustup-init\.sh -y --profile minimal --default-toolchain \$rustVersion\s+--target {target}"
            )));
    }
}

#[test]
fn each_entry_requires_the_rust_core_and_checks_the_apk_for_it() {
    for entry in template() {
        let output = entry.value(&regex(r"output: (\S+)"));
        entry
            // Inside a printf, so these line breaks are written out.
            .has(r"user_defines:\n    linthra:\n      require_rust: true")
            .has(&format!("python3 scripts/check_apk_rust_core.py {output}"))
            .has_in_order(&["require_rust", "pub get --enforce-lockfile"]);
    }
}

/// F-Droid's scanner stops a build at any binary file with one of these
/// extensions, or none, wherever it is in the sources.
fn stops_fdroids_scanner(path: &str) -> bool {
    let name = path.rsplit('/').next().unwrap_or(path);
    let extension = name.trim_start_matches('.').rsplit_once('.');
    if !matches!(extension, None | Some((_, "bin" | "out" | "exe"))) {
        return false;
    }
    let bytes = std::fs::read(repo_path(path)).unwrap_or_default();
    let is_text = |b: &u8| matches!(b, 7..=10 | 12 | 13 | 27 | 0x20..=0x7e | 0x80..);
    !bytes.iter().take(1024).all(is_text)
}

#[test]
fn each_entry_deletes_the_binaries_fdroids_scanner_refuses() {
    let tracked = run(Command::new("git").args(["ls-files", "-z"]));
    if tracked.code != Some(0) {
        // A source archive.
        return;
    }
    let refused: Vec<&str> = tracked
        .stdout
        .split('\0')
        .filter(|path| !path.is_empty() && stops_fdroids_scanner(path))
        .collect();
    assert!(!refused.is_empty(), "the fuzzing seeds are binary files");
    for entry in template() {
        let deleted = entry.value(&regex(r"\n    scandelete:\n((?:      - \S+\n)+)"));
        let deleted: Vec<&str> = regex(r"- (\S+)")
            .captures_iter(deleted)
            .map(|folder| folder.get(1).expect("a folder").as_str())
            .collect();
        for path in &refused {
            assert!(
                deleted
                    .iter()
                    .any(|folder| path.starts_with(&format!("{folder}/"))),
                "F-Droid refuses {path}, and {} doesn't delete it",
                entry.name()
            );
        }
    }
}

#[test]
fn each_entry_links_with_the_pinned_flutters_ndk() {
    build_gradle().has("ndkVersion = flutter.ndkVersion");

    let config = super::dependency_update_guardrails::package_config();
    let flutter = config["flutterRoot"].as_str().expect("the Flutter SDK");
    let extension = std::fs::read_to_string(format!(
        "{}/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt",
        flutter.strip_prefix("file://").expect("a local SDK")
    ))
    .expect("the SDK's Gradle plugin");
    let extension = Text::new("FlutterExtension.kt", extension);
    let ndk = extension.value(&regex(r#"val ndkVersion: String = "([^"]+)""#));
    for entry in template() {
        entry.has(&format!("    ndk: {ndk}\n"));
    }
}

/// A manual fdroiddata entry pins the full SHA behind the tag, never the tag's
/// name. (The format only: CI's shallow clones don't have the older commits.)
#[test]
fn every_commit_is_a_full_sha() {
    let metadata = metadata();
    let commits = metadata.values(&lines(r"^\s*commit:\s*(\S+)"));
    assert!(!commits.is_empty());
    for commit in commits {
        Text::new("a build's commit", commit).matches(&regex("^[0-9a-f]{40}$"));
    }
}
