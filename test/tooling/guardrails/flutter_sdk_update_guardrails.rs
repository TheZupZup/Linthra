//! Guardrails for the automatic Flutter SDK updater (#362).
//!
//! It may do exactly one thing: notice that the official stable channel has
//! moved past `.flutter-version` and propose the new number. Everything else
//! about it is a safety boundary:
//!
//!   * it follows the *stable* channel only, and only bare `MAJOR.MINOR.PATCH`
//!     releases published under a `stable/` archive;
//!   * it fails loudly on data it cannot trust rather than guessing a target,
//!     and never proposes a downgrade;
//!   * a patch or minor opens one reusable draft PR that changes
//!     `.flutter-version` and nothing else;
//!   * a major changes nothing at all and files an issue instead;
//!   * it never merges, and the PR it opens runs the normal CI;
//!   * the CI fixer leaves its branch alone, so an SDK bump that needs an API
//!     migration stays red for a human.
//!
//! Every case here is offline, on made-up release manifests.

use linthra_guardrails::{file, python, Outcome, TempDir, Text};
use serde_json::{json, Value};

use super::dependency_update_guardrails::{file_guard, may_only_change, NEVER_UPDATED};

const CHECKER: &str = "scripts/check_flutter_sdk_update.py";

/// A release, shaped like the official manifest's.
fn release(version: &str, channel: &str) -> Value {
    json!({
        "hash": format!("hash-{channel}-{version}"),
        "channel": channel,
        "version": version,
        "dart_sdk_version": "3.0.0",
        "dart_sdk_arch": "x64",
        "release_date": "2026-01-01T00:00:00.000000Z",
        "archive": format!("{channel}/linux/flutter_linux_{version}-{channel}.tar.xz"),
        "sha256": format!("sha-{version}"),
    })
}

/// A stable release whose archive isn't the one it should have.
fn stable_with_archive(version: &str, archive: Value) -> Value {
    let mut release = release(version, "stable");
    release["archive"] = archive;
    release
}

fn manifest(releases: Vec<Value>, stable: &str) -> String {
    json!({
        "base_url": "https://storage.googleapis.com/flutter_infra_release/releases",
        "current_release": {
            "stable": format!("hash-stable-{stable}"),
            "beta": "hash-beta-unused",
            "dev": "hash-dev-unused",
        },
        "releases": releases,
    })
    .to_string()
}

fn check_manifest(current: &str, manifest: &str) -> Outcome {
    let temp = TempDir::new();
    let path = temp.write("releases_linux.json", manifest);
    python(
        CHECKER,
        &["--current", current, "--json", "--releases-file", &path],
    )
}

/// What the checker says when these are the stable releases, the first one the
/// channel's current, and these are other rows of the manifest.
fn check(current: &str, stable: &[&str], others: &[Value]) -> Outcome {
    let mut releases: Vec<Value> = stable
        .iter()
        .map(|version| release(version, "stable"))
        .collect();
    releases.extend_from_slice(others);
    check_manifest(
        current,
        &manifest(releases, stable.first().copied().unwrap_or("")),
    )
}

/// The checker's answer.
struct Answer(Value);

impl Answer {
    #[track_caller]
    fn of(outcome: &Outcome) -> Self {
        outcome.succeeds();
        Answer(serde_json::from_str(&outcome.stdout).expect("a JSON answer"))
    }

    fn get(&self, key: &str) -> Text {
        Text::new(key, self.0[key].as_str().unwrap_or(""))
    }

    #[track_caller]
    fn is(&self, key: &str, expected: &str) -> &Self {
        assert_eq!(&*self.get(key), expected, "{key} of {}", self.0);
        self
    }
}

/// Which target it gives, with only these other rows beside a 1.2.4.
#[track_caller]
fn ignores(others: &[Value]) -> Answer {
    let answer = Answer::of(&check("1.2.3", &["1.2.4"], others));
    answer.is("latest", "1.2.4").is("status", "patch");
    answer
}

// The gap between the pin and stable.

#[test]
fn it_classifies_the_gap() {
    for (stable, status, latest) in [
        (&["1.2.3", "1.2.2", "1.1.9"][..], "up-to-date", "1.2.3"),
        (&["1.2.4", "1.2.3"], "patch", "1.2.4"),
        (&["1.3.0", "1.2.9"], "minor", "1.3.0"),
        // The channel may be several lines past the pin.
        (&["1.5.0", "1.2.9", "1.2.3"], "minor", "1.5.0"),
        (&["2.0.0", "1.2.9"], "major", "2.0.0"),
    ] {
        Answer::of(&check("1.2.3", stable, &[]))
            .is("status", status)
            .is("latest", latest);
    }
}

/// The workflow only files an issue for a major, so the maintainer should still
/// see where the current line is.
#[test]
fn a_major_update_still_reports_the_newest_release_on_the_old_major() {
    Answer::of(&check("1.2.3", &["2.0.0", "1.2.9"], &[])).is("latest_in_current_major", "1.2.9");
}

/// A hotfix on an older line can be published after a newer line exists.
#[test]
fn the_highest_version_wins_whatever_the_manifests_order() {
    for order in [
        ["1.2.9", "1.5.0", "1.4.0"],
        ["1.4.0", "1.2.9", "1.5.0"],
        ["1.5.0", "1.4.0", "1.2.9"],
    ] {
        Answer::of(&check("1.2.3", &order, &[])).is("latest", "1.5.0");
    }
}

/// The workflow uses this to compare the version already on its branch with the
/// one it is about to propose. Nothing was checked against the channel, and it
/// must not claim it was.
#[test]
fn it_classifies_two_versions_with_no_manifest_at_all() {
    for (latest, status) in [
        ("1.2.3", "up-to-date"),
        ("1.2.4", "patch"),
        ("1.3.0", "minor"),
        ("2.0.0", "major"),
    ] {
        let outcome = python(
            CHECKER,
            &["--current", "1.2.3", "--latest", latest, "--json"],
        );
        Answer::of(&outcome)
            .is("status", status)
            .is("stable_confirmed", "false");
    }
}

#[test]
fn it_reads_the_pin_file_when_it_is_given_no_version() {
    let pin = file(".flutter-version");
    let outcome = python(CHECKER, &["--latest", pin.trim(), "--json"]);
    Answer::of(&outcome)
        .is("current", pin.trim())
        .is("status", "up-to-date");
}

// Stable releases, and nothing else.

#[test]
fn a_release_of_another_channel_is_never_the_target() {
    ignores(&[release("9.9.9", "beta"), release("1.3.0", "beta")]);
    ignores(&[release("8.0.0", "dev"), release("9.0.0", "master")]);
}

/// `-0.N.pre` builds are how Flutter labels pre-releases, and the manifest
/// still carries `v`-prefixed and `+hotfix` tags from the 1.x era. None is a
/// version this updater can pin to.
#[test]
fn a_stable_row_that_is_not_a_bare_version_is_skipped() {
    ignores(&[
        release("1.9.0-0.1.pre", "stable"),
        release("1.8.0-hotfix.2", "stable"),
        release("v1.12.13+hotfix.9", "stable"),
        release("v1.2.1", "stable"),
    ]);
}

/// A row that claims stable but names no archive under stable/ contradicts
/// itself, or can't be installed by the pinned setup path.
#[test]
fn a_stable_row_with_no_stable_archive_is_refused() {
    let mut missing = release("7.0.0", "stable");
    missing
        .as_object_mut()
        .expect("an object")
        .remove("archive");
    for broken in [
        missing,
        stable_with_archive("7.0.0", Value::Null),
        stable_with_archive("7.0.0", json!("")),
        stable_with_archive("7.0.0", json!("beta/linux/flutter_linux_7.0.0-beta.tar.xz")),
    ] {
        ignores(&[broken])
            .get("notes")
            .has("archive is not under stable/");
    }
}

/// The other half of the rule: an ordinary row is still a candidate.
#[test]
fn reaching_a_target_at_all_is_the_confirmation_it_is_stable() {
    let answer = Answer::of(&check("1.2.3", &["1.2.4", "7.0.0"], &[]));
    answer
        .is("latest", "7.0.0")
        .is(
            "latest_archive",
            "stable/linux/flutter_linux_7.0.0-stable.tar.xz",
        )
        .is("latest_hash", "hash-stable-7.0.0")
        .is("stable_confirmed", "true");
}

/// If current_release.stable lags the highest stable version published, the
/// higher one still wins, and the disagreement is reported.
#[test]
fn the_manifests_stable_pointer_is_checked_not_obeyed_blindly() {
    let releases = vec![release("1.5.0", "stable"), release("1.4.0", "stable")];
    let answer = Answer::of(&check_manifest("1.2.3", &manifest(releases, "1.4.0")));
    answer.is("latest", "1.5.0").is("pointer_version", "1.4.0");
    answer.get("notes").has("using the highest version");
}

// Data it cannot trust. Each must fail, never read as "no update".

#[track_caller]
fn refuses(outcome: &Outcome, saying: &str) {
    outcome.fails();
    outcome.stderr.has(saying);
}

#[test]
fn it_never_proposes_a_downgrade() {
    refuses(&check("2.0.0", &["1.9.9", "1.9.8"], &[]), "downgrade");
    refuses(
        &python(
            CHECKER,
            &["--current", "1.3.0", "--latest", "1.2.9", "--json"],
        ),
        "downgrade",
    );
}

#[test]
fn a_malformed_version_is_refused() {
    for bad in [
        "1.2",
        "1",
        "",
        "v1.2.3",
        "1.2.3-hotfix.1",
        "1.2.3.4",
        "stable",
        "1.2.x",
    ] {
        refuses(&check(bad, &["9.9.9"], &[]), "--current");
    }
    refuses(
        &python(CHECKER, &["--current", "1.2.3", "--latest", "1.3"]),
        "--latest",
    );
}

#[test]
fn a_manifest_that_is_not_one_is_refused() {
    for (manifest, saying) in [
        ("not json at all", "not valid JSON"),
        ("[]", "not a JSON object"),
        ("{\"current_release\": {}}", "releases"),
        ("{\"releases\": []}", "no releases"),
        ("{\"releases\": [\"3.0.0\"]}", "not an object"),
    ] {
        refuses(&check_manifest("1.2.3", manifest), saying);
    }
}

/// No usable candidate is an error, not a silent "up to date" that would hide a
/// stalled updater.
#[test]
fn a_manifest_with_no_usable_stable_release_is_refused() {
    refuses(
        &check("1.2.3", &[], &[release("1.9.0", "beta")]),
        "no usable `stable` release",
    );
    refuses(
        &check(
            "1.2.3",
            &[],
            &[
                stable_with_archive("1.2.4", json!("")),
                stable_with_archive("1.3.0", Value::Null),
            ],
        ),
        "no usable `stable` release",
    );
}

#[test]
fn a_manifest_that_is_missing_or_not_over_https_is_refused() {
    refuses(
        &python(
            CHECKER,
            &[
                "--current",
                "1.2.3",
                "--releases-file",
                "does-not-exist.json",
            ],
        ),
        "not found",
    );
    refuses(
        &python(
            CHECKER,
            &[
                "--current",
                "1.2.3",
                "--releases-url",
                "http://example.com/releases.json",
            ],
        ),
        "https",
    );
}

#[test]
fn it_reports_itself_to_the_workflow_in_plain_lines() {
    let temp = TempDir::new();
    let outcome = python(
        CHECKER,
        &[
            "--current",
            "1.2.3",
            "--latest",
            "1.3.0",
            "--github-output",
            &temp.at("out"),
            "--quiet",
        ],
    );
    outcome.succeeds();
    let written = temp.read("out");
    for line in ["status=minor", "current=1.2.3", "latest=1.3.0"] {
        assert!(written.lines().any(|found| found == line), "{written:?}");
    }
}

/// Detection and publication are apart on purpose: nothing the script does can
/// move the pin.
#[test]
fn it_only_reads_and_classifies() {
    file(CHECKER).lacks_all(&[
        "write_text",
        "git commit",
        "git push",
        "gh pr create",
        "gh issue create",
    ]);
}

// What its PR may change.

#[test]
fn its_pr_may_only_change_the_flutter_pin() {
    may_only_change("flutter-sdk", ".flutter-version", &NEVER_UPDATED);
    may_only_change(
        "flutter-sdk",
        ".flutter-version",
        &[
            // A human re-resolves it: the F-Droid build resolves from it.
            "pubspec.lock",
            ".java-version",
            "android/settings.gradle",
            "android/gradle/wrapper/gradle-wrapper.properties",
        ],
    );
    // Not even alone, in either direction.
    file_guard("flutter-sdk", &["pubspec.lock"]).fails();
    file_guard("dart-packages", &[".flutter-version"]).fails();
}

// The workflow.

fn workflow() -> Text {
    file(".github/workflows/flutter-sdk-updates.yml")
}

/// The comparison must not live in YAML, where it cannot be tested offline, and
/// a `deps/` branch would inherit the Dart updater's lockfile-only allowlist.
#[test]
fn the_workflow_runs_the_script_weekly_or_by_hand_on_its_own_branch() {
    workflow()
        .has_all(&[
            "schedule:",
            "cron:",
            "workflow_dispatch:",
            "scripts/check_flutter_sdk_update.py",
            "UPDATE_BRANCH: toolchain/flutter-sdk",
        ])
        .lacks("UPDATE_BRANCH: deps/");
}

/// Writes are opted into per job. And with no SDK, no analyzer, no formatter
/// and no code generation, it has no way to "fix" the repo even if it wanted
/// to: a bump that breaks the app stays red for a human.
#[test]
fn the_workflow_starts_read_only_and_never_merges_or_migrates_anything() {
    workflow()
        .has("permissions:\n  contents: read")
        .lacks_all(&[
            "gh pr merge",
            "--auto",
            "--admin",
            "--squash",
            "--rebase",
            "enable_pr_auto_merge",
        ])
        .lacks_all(&["setup-flutter", "dart format", "codex", "build_runner"]);
}

fn pr_job() -> Text {
    workflow().job("sdk-pr")
}

#[test]
fn only_a_patch_or_a_minor_reaches_the_pr() {
    pr_job()
        .has_all(&[
            "needs.check.outputs.status == 'patch'",
            "needs.check.outputs.status == 'minor'",
        ])
        .lacks("status == 'major'");
}

/// github.token cannot start CI on the PR it opens. A missing token fails the
/// run when there is something to publish, and never a quiet week.
#[test]
fn the_pr_is_published_with_the_token_that_starts_ci() {
    pr_job()
        .has_all(&[
            "secrets.DEPENDENCY_UPDATE_TOKEN",
            "DEPENDENCY_UPDATE_TOKEN is required",
            "exit 1",
        ])
        .lacks("GH_TOKEN: ${{ github.token }}");
    workflow().job("check").lacks("DEPENDENCY_UPDATE_TOKEN");
}

#[test]
fn it_reuses_one_draft_pr_against_main() {
    pr_job().has_all(&[
        "gh pr create",
        "--draft",
        "--base main",
        "--state open --json number",
        "gh pr edit",
    ]);
}

/// Ownership is decided by author *and* subject, so a human commit on the
/// branch is always foreign. A branch that already proposes something newer
/// means the data is wrong.
#[test]
fn it_neither_pushes_over_other_commits_nor_rewinds_its_own() {
    pr_job().has_all(&[
        "--force-with-lease",
        "foreign",
        "\"$author\" == \"github-actions[bot]\"",
        "Refusing to rewind the open PR",
    ]);
}

#[test]
fn it_writes_the_pin_and_nothing_else_and_checks_that_before_committing() {
    pr_job()
        .has_all(&[
            "check_dependency_update_files.sh --kind flutter-sdk",
            "> .flutter-version",
            "git add .flutter-version",
        ])
        .lacks_all(&["git add -A", "git add .\n", "git add pubspec"]);
}

#[test]
fn the_pr_says_what_a_reviewer_needs() {
    pr_job().has_all(&[
        "Currently pinned",
        "Proposed",
        "Stable channel",
        "confirmed",
        "may be red",
        "F-Droid",
        "reproducib",
        "auto-merge",
        "#362",
    ]);
}

/// It changes nothing in the repository, and needs none of the publication
/// token's reach.
#[test]
fn a_major_only_files_one_issue() {
    workflow()
        .job("major-issue")
        .has_all(&[
            "needs.check.outputs.status == 'major'",
            "issues: write",
            "gh issue create",
            "gh issue edit",
            // Finds its own issue by title, or the maintainer gets a new one
            // every Monday.
            "select(.title == env.TITLE)",
        ])
        .has_all(&[
            "Currently pinned",
            "New stable major",
            "manual",
            "F-Droid",
            "reproduc",
            "#362",
        ])
        .lacks_all(&[
            "gh pr create",
            "git commit",
            "git push",
            "git checkout -B",
            "> .flutter-version",
            "DEPENDENCY_UPDATE_TOKEN",
        ]);
}

/// A prefix match would hold every human toolchain/* PR to the pin alone.
#[test]
fn ci_guards_exactly_the_updaters_branch_with_the_same_script() {
    file(".github/workflows/ci.yml")
        .has_all(&[
            "github.head_ref == 'toolchain/flutter-sdk'",
            "./scripts/check_dependency_update_files.sh --kind flutter-sdk",
        ])
        .lacks("startsWith(github.head_ref, 'toolchain/')");
}

#[test]
fn the_documentation_describes_it() {
    file("docs/development/dependency-updates.md")
        .has_all(&[
            ".flutter-version",
            "flutter-sdk-updates.yml",
            "toolchain/flutter-sdk",
            "check_flutter_sdk_update.py",
            "flutter_infra_release",
            "DEPENDENCY_UPDATE_TOKEN",
            "F-Droid",
        ])
        .lacks("the Flutter SDK itself, Gradle, AGP, Kotlin");
}
