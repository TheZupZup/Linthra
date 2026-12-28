//! Guardrails for the automatic Gradle, AGP and Kotlin updater (#362, its fifth
//! and last phase).
//!
//! It may do exactly one thing per tool: notice that a newer stable release
//! exists *on the major line this repository already ships*, and propose that
//! one version number. Everything else about it is a safety boundary:
//!
//!   * it reads first-party release indexes, and only bare `MAJOR.MINOR.PATCH`
//!     releases from them;
//!   * "newest on our major" and "newest overall" are two independent answers,
//!     so a new major can never hide a later patch on the line we ship, and a
//!     later patch can never smuggle in a major;
//!   * it fails loudly on data it cannot trust rather than guessing a target,
//!     and never proposes a downgrade;
//!   * each tool gets one reusable draft PR on its own branch, changing one
//!     version string and nothing else;
//!   * a major changes nothing at all and files an issue instead;
//!   * it never merges, the PRs it opens run the normal CI, and the CI fixer
//!     leaves its branches alone.
//!
//! The sharp edge: **AGP and Kotlin are pinned in the same file**, so a list of
//! allowed files cannot tell those two apart. The boundary between them is held
//! against the file's real content, and tested here on this repository's own
//! `android/settings.gradle`.
//!
//! Every case is offline, on made-up release indexes, and no pin is changed.
//! test/tooling/android_toolchain_update_test.py unit-tests the parsers.

use std::process::Command;

use linthra_guardrails::{file, python, regex, run, Outcome, TempDir, Text};
use regex::Regex;
use serde_json::{json, Value};

use super::dependency_update_guardrails::{file_guard, may_only_change, NEVER_UPDATED};

const TOOLS: [&str; 3] = ["gradle", "agp", "kotlin"];
const CHECKER: &str = "scripts/check_android_toolchain_update.py";
const WRITER: &str = "scripts/set_android_toolchain_pin.py";
const CONTENT_GUARD: &str = "scripts/check_toolchain_pin_diff.py";

const SETTINGS: &str = "android/settings.gradle";
const WRAPPER: &str = "android/gradle/wrapper/gradle-wrapper.properties";

/// The file `tool` is pinned in.
fn pin_file(tool: &str) -> &'static str {
    match tool {
        "gradle" => WRAPPER,
        _ => SETTINGS,
    }
}

// The release indexes, as upstream publishes them.

/// A release, shaped like Gradle's own index's.
fn gradle_entry(version: &str) -> Value {
    json!({
        "version": version,
        "buildTime": "20260101000000+0000",
        "commitId": format!("commit-{version}"),
        "current": false,
        "snapshot": false,
        "nightly": false,
        "releaseNightly": false,
        "activeRc": false,
        "rcFor": "",
        "milestoneFor": "",
        "broken": false,
        "downloadUrl": format!(
            "https://services.gradle.org/distributions/gradle-{version}-bin.zip"
        ),
        "checksumUrl": format!(
            "https://services.gradle.org/distributions/gradle-{version}-bin.zip.sha256"
        ),
        "released": true,
        "final": true,
    })
}

/// The same with some of its fields changed.
fn gradle_entry_with(version: &str, changes: Value) -> Value {
    let mut entry = gradle_entry(version);
    for (key, value) in changes.as_object().expect("an object") {
        entry[key] = value.clone();
    }
    entry
}

fn gradle_index(versions: &[&str], others: &[Value]) -> String {
    let mut entries: Vec<Value> = versions
        .iter()
        .map(|version| gradle_entry(version))
        .collect();
    entries.extend_from_slice(others);
    json!(entries).to_string()
}

fn maven_metadata(group: &str, artifact: &str, versions: &[&str]) -> String {
    let newest = versions.last().expect("a version");
    let listed: String = versions
        .iter()
        .map(|version| format!("      <version>{version}</version>\n"))
        .collect();
    format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<metadata>\n  \
         <groupId>{group}</groupId>\n  <artifactId>{artifact}</artifactId>\n  \
         <versioning>\n    <latest>{newest}</latest>\n    <release>{newest}</release>\n    \
         <versions>\n{listed}    </versions>\n  </versioning>\n</metadata>\n"
    )
}

/// The index `tool` would fetch, holding exactly these releases.
fn index(tool: &str, versions: &[&str]) -> String {
    match tool {
        "gradle" => gradle_index(versions, &[]),
        "agp" => maven_metadata("com.android.tools.build", "gradle", versions),
        _ => maven_metadata("org.jetbrains.kotlin", "kotlin-gradle-plugin", versions),
    }
}

// The checker.

fn check_index(tool: &str, current: &str, index: &str) -> Outcome {
    let temp = TempDir::new();
    let path = temp.write("index", index);
    python(
        CHECKER,
        &[
            "--tool",
            tool,
            "--current",
            current,
            "--versions-file",
            &path,
            "--json",
        ],
    )
}

fn check_latest(tool: &str, current: &str, latest: &str) -> Outcome {
    python(
        CHECKER,
        &[
            "--tool",
            tool,
            "--current",
            current,
            "--latest",
            latest,
            "--json",
        ],
    )
}

/// The checker's answer for one tool.
struct Answer(Value);

impl Answer {
    #[track_caller]
    fn of(tool: &str, outcome: &Outcome) -> Self {
        outcome.succeeds();
        let answers: Value = serde_json::from_str(&outcome.stdout).expect("a JSON answer");
        Answer(answers[tool].clone())
    }

    fn get(&self, key: &str) -> Text {
        let value = match &self.0[key] {
            Value::String(text) => text.clone(),
            Value::Null => String::new(),
            other => other.to_string(),
        };
        Text::new(key, value)
    }

    #[track_caller]
    fn is(&self, key: &str, expected: &str) -> &Self {
        assert_eq!(&*self.get(key), expected, "{key} of {}", self.0);
        self
    }
}

#[track_caller]
fn check(tool: &str, current: &str, versions: &[&str]) -> Answer {
    Answer::of(tool, &check_index(tool, current, &index(tool, versions)))
}

/// Gradle's answer on 8.2.3, with only these others in its index.
#[track_caller]
fn gradle_ignores(others: &[Value]) -> Answer {
    let outcome = check_index("gradle", "8.2.3", &gradle_index(&["8.2.3"], others));
    let answer = Answer::of("gradle", &outcome);
    answer.is("latest_in_current_major", "8.2.3");
    answer
}

#[track_caller]
fn refuses(outcome: &Outcome, saying: &str) {
    outcome.exits(2);
    outcome.stderr.has(saying);
}

// The gap between a pin and upstream.

#[test]
fn it_classifies_the_gap_on_the_pinned_major() {
    for tool in TOOLS {
        for (versions, status, latest) in [
            (&["8.2.3", "8.2.2", "8.1.9"][..], "up-to-date", "8.2.3"),
            (&["8.2.4", "8.2.3"], "patch", "8.2.4"),
            (&["8.3.0", "8.2.9"], "minor", "8.3.0"),
            (&["8.5.0", "8.2.9", "8.2.3"], "minor", "8.5.0"),
        ] {
            check(tool, "8.2.3", versions)
                .is("status", status)
                .is("latest_in_current_major", latest)
                .is("major_status", "none");
        }
    }
}

/// `status` drives the PR, and stays inside the pinned major: nothing about a
/// major can reach it.
#[test]
fn a_newer_major_asks_for_an_issue_never_a_pin_change() {
    for tool in TOOLS {
        check(tool, "8.2.3", &["9.0.0", "8.2.3"])
            .is("status", "up-to-date")
            .is("latest_in_current_major", "8.2.3")
            .is("major_status", "available")
            .is("major_latest", "9.0.0");
    }
}

/// What this updater exists for: with 8.15.0 and 9.0.0 both out, being on 8.14
/// gives a PR for the one *and* an issue for the other. Neither swallows the
/// other.
#[test]
fn an_update_on_the_current_major_and_a_newer_major_are_reported_together() {
    check("gradle", "8.14.5", &["9.0.0", "8.15.0", "8.14.5"])
        .is("status", "minor")
        .is("latest_in_current_major", "8.15.0")
        .is("major_status", "available")
        .is("major_latest", "9.0.0")
        .is("latest", "9.0.0");
}

#[test]
fn a_newer_major_never_becomes_the_proposed_version() {
    for (versions, proposed) in [
        (&["9.0.0", "8.2.3"][..], "8.2.3"),
        (&["9.9.9", "8.2.4", "8.2.3"], "8.2.4"),
        (&["10.0.0", "9.0.0", "8.3.0"], "8.3.0"),
    ] {
        check("agp", "8.2.3", versions).is("latest_in_current_major", proposed);
    }
}

/// The two lists are what the workflow branches on.
#[test]
fn each_answer_is_routed_to_the_right_job() {
    for (versions, pr, issue) in [
        (
            &["9.0.0", "8.15.0", "8.14.5"][..],
            "pr_tools=[\"gradle\"]",
            "issue_tools=[\"gradle\"]",
        ),
        (&["8.14.5", "8.14.4"], "pr_tools=[]", "issue_tools=[]"),
    ] {
        let temp = TempDir::new();
        let index = temp.write("index", &index("gradle", versions));
        python(
            CHECKER,
            &[
                "--tool",
                "gradle",
                "--current",
                "8.14.5",
                "--versions-file",
                &index,
                "--github-output",
                &temp.at("out"),
                "--quiet",
            ],
        )
        .succeeds();
        temp.read("out").has_all(&[pr, issue]);
    }
}

/// Gradle's own index lists a hotfix on an older line after a newer line.
#[test]
fn the_highest_version_wins_whatever_the_order_upstream() {
    for tool in TOOLS {
        for order in [
            ["8.2.9", "8.5.0", "8.4.0"],
            ["8.4.0", "8.2.9", "8.5.0"],
            ["8.5.0", "8.4.0", "8.2.9"],
        ] {
            check(tool, "8.2.3", &order).is("latest_in_current_major", "8.5.0");
        }
    }
}

#[test]
fn it_reads_the_pin_file_when_it_is_given_no_version() {
    for tool in TOOLS {
        let outcome = python(CHECKER, &["--tool", tool, "--latest", "99.0.0", "--json"]);
        Answer::of(tool, &outcome).is("current", &pin(tool, &file(pin_file(tool))));
    }
}

/// The workflow uses this to compare the version already on a branch with the
/// one it is about to propose. No index was read, so nothing may claim the
/// target was confirmed published.
#[test]
fn it_classifies_two_versions_with_no_index_at_all() {
    for (latest, status) in [
        ("8.2.3", "up-to-date"),
        ("8.2.4", "patch"),
        ("8.3.0", "minor"),
        ("9.0.0", "major"),
    ] {
        Answer::of("gradle", &check_latest("gradle", "8.2.3", latest))
            .is("status", status)
            .is("stable_confirmed", "false");
    }
}

// Final releases, and nothing else.

#[test]
fn a_gradle_release_that_is_not_final_is_never_the_target() {
    let not_final = |version: &str, mut changes: Value| {
        changes["final"] = json!(false);
        gradle_entry_with(version, changes)
    };
    gradle_ignores(&[
        not_final("8.3.0-rc-1", json!({"activeRc": true})),
        not_final("8.4.0-milestone-1", json!({"milestoneFor": "8.4.0"})),
    ])
    .is("prereleases_skipped", "2");
    gradle_ignores(&[
        not_final("8.9.0-20260101000000+0000", json!({"snapshot": true})),
        not_final("8.9.0-20260102000000+0000", json!({"releaseNightly": true})),
    ]);
}

#[test]
fn a_gradle_release_that_claims_final_but_contradicts_itself_is_refused() {
    for contradiction in [
        json!({"broken": true}),
        json!({"snapshot": true}),
        json!({"nightly": true}),
        json!({"activeRc": true}),
        json!({"rcFor": "8.9.0"}),
        json!({"milestoneFor": "8.9.0"}),
    ] {
        gradle_ignores(&[gradle_entry_with("8.9.0", contradiction)])
            .get("notes")
            .has("claims final");
    }
}

/// A version this repository could not download from the wrapper's own host is
/// not one to propose.
#[test]
fn a_gradle_release_served_from_an_unexpected_host_is_refused() {
    let url = json!({"downloadUrl": "https://example.invalid/gradle-8.9.0-bin.zip"});
    gradle_ignores(&[gradle_entry_with("8.9.0", url)])
        .get("notes")
        .has("downloadUrl");
}

/// `8.14` is a real Gradle release, but a pin file holds a bare triple.
#[test]
fn gradles_two_number_versions_are_not_candidates() {
    gradle_ignores(&[gradle_entry("8.14")]).is("malformed_skipped", "1");
}

#[test]
fn maven_prereleases_of_every_flavour_are_ignored() {
    let versions = [
        "8.2.3",
        "8.3.0-alpha01",
        "8.3.0-beta02",
        "8.3.0-rc01",
        "8.3.0-RC",
        "8.3.0-Beta1",
        "8.3.0-M1",
        "8.3.0-SNAPSHOT",
        "8.3.0-eap-1",
        "8.3.0-dev-123",
        "8.3.0-preview",
    ];
    for tool in ["agp", "kotlin"] {
        check(tool, "8.2.3", &versions)
            .is("latest_in_current_major", "8.2.3")
            .is("prereleases_skipped", "10");
    }
}

/// Kotlin's own metadata routinely names an -RC build in `<release>`.
#[test]
fn mavens_latest_and_release_pointers_are_not_obeyed() {
    let metadata = index("kotlin", &["2.2.21", "2.3.0-RC"]);
    Text::new("the metadata", &*metadata).has("<release>2.3.0-RC</release>");
    Answer::of("kotlin", &check_index("kotlin", "2.2.21", &metadata))
        .is("latest_in_current_major", "2.2.21")
        .is("status", "up-to-date");
}

#[test]
fn reaching_a_target_at_all_is_the_confirmation_it_is_published() {
    check("kotlin", "2.2.21", &["2.2.30", "2.2.21"])
        .is("stable_confirmed", "true")
        .is("releases_considered", "2");
}

/// The major line is still sound, but a human should know the index has never
/// heard of the version we ship.
#[test]
fn a_pin_that_is_unknown_upstream_is_reported_but_still_classified() {
    let answer = check("kotlin", "2.2.21", &["2.2.30", "2.2.20"]);
    answer.is("status", "patch");
    answer.get("notes").has("not listed");
}

// Data it cannot trust.

#[test]
fn it_never_proposes_a_downgrade() {
    for tool in TOOLS {
        let older = index(tool, &["8.2.3", "8.1.0"]);
        refuses(&check_index(tool, "8.9.9", &older), "downgrade");
    }
    refuses(&check_latest("agp", "8.2.3", "8.2.2"), "downgrade");
}

#[test]
fn a_malformed_version_is_refused() {
    for bad in [
        "",
        "latest",
        "8",
        "8.2",
        "8.2.3.4",
        "v8.2.3",
        "8.2.3-rc1",
        "../../etc/passwd",
    ] {
        check_latest("gradle", bad, "9.9.9").exits(2);
    }
    check_latest("gradle", "8.2.3", "newest").exits(2);
}

/// Structurally wrong, rather than merely full of versions we do not want.
#[test]
fn a_gradle_index_that_is_not_one_is_refused() {
    for index in ["{{{", "{\"versions\": []}", "[]", "[\"8.2.3\"]", "[null]"] {
        check_index("gradle", "8.2.3", index).exits(2);
    }
}

#[test]
fn maven_metadata_that_is_not_any_is_refused() {
    const ARTIFACT: &str = "<groupId>org.jetbrains.kotlin</groupId>\
                            <artifactId>kotlin-gradle-plugin</artifactId>";
    for metadata in [
        "this is not xml",
        "<html><body>nothing to see</body></html>",
        &format!("<metadata>{ARTIFACT}</metadata>"),
        &format!("<metadata>{ARTIFACT}<versioning><versions></versions></versioning></metadata>"),
    ] {
        check_index("kotlin", "2.2.21", metadata).exits(2);
    }
}

/// A redirect or a mistake in the URL must not make the updater track someone
/// else's version numbers.
#[test]
fn metadata_for_a_different_artifact_is_refused() {
    let other = maven_metadata("com.example", "something-else", &["9.9.9"]);
    refuses(&check_index("kotlin", "2.2.21", &other), "wrong artifact");
}

#[test]
fn metadata_declaring_entities_is_refused_before_it_is_parsed() {
    let metadata = format!(
        "<!DOCTYPE metadata [<!ENTITY a \"b\">]>\n{}",
        index("kotlin", &["2.2.21"])
    );
    refuses(
        &check_index("kotlin", "2.2.21", &metadata),
        "refusing to parse",
    );
}

/// Not "the tool dropped a line": an index with no 8.x at all is not describing
/// the tool we think it is.
#[test]
fn an_index_with_nothing_on_our_major_is_refused() {
    refuses(
        &check_index(
            "agp",
            "8.2.3",
            &index("agp", &["8.3.0-alpha01", "8.3.0-rc01"]),
        ),
        "no usable stable release",
    );
    refuses(
        &check_index("agp", "8.2.3", &index("agp", &["9.1.0"])),
        "pinned major line",
    );
}

#[test]
fn a_missing_index_is_refused() {
    python(
        CHECKER,
        &[
            "--tool",
            "gradle",
            "--current",
            "8.2.3",
            "--versions-file",
            &TempDir::new().at("not-here.json"),
        ],
    )
    .exits(2);
}

/// Detection and publication are apart on purpose: nothing the script does can
/// move a pin.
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

// Which files an update may change.

#[test]
fn each_tools_pr_may_only_change_its_own_pin_file() {
    for tool in TOOLS {
        may_only_change(tool, pin_file(tool), &NEVER_UPDATED);
        may_only_change(
            tool,
            pin_file(tool),
            &[
                "pubspec.lock",
                ".flutter-version",
                ".java-version",
                "android/app/build.gradle",
                "docs/development/dependency-updates.md",
            ],
        );
    }
}

/// Three more kinds must not have turned the lists into one.
#[test]
fn no_updater_can_write_anothers_file() {
    file_guard("gradle", &[SETTINGS]).fails();
    file_guard("agp", &[WRAPPER]).fails();
    file_guard("kotlin", &[WRAPPER]).fails();
    for path in [SETTINGS, WRAPPER] {
        file_guard("dart-packages", &[path]).fails();
        file_guard("flutter-sdk", &[path]).fails();
    }
}

// What changed inside the file, which its name cannot say. Tested on the
// repository's real pin files, comments and all.
//
// These readers are apart from scripts/toolchain_pins.py on purpose: a test
// that reused it could not catch it being wrong.

fn pin_pattern(tool: &str) -> Regex {
    regex(match tool {
        "gradle" => r"(distributionUrl=\S*?/gradle-)([^-]+)(-(?:all|bin)\.zip)",
        "agp" => r#"(id\s+"com\.android\.application"\s+version\s+")([^"]+)(")"#,
        _ => r#"(id\s+"org\.jetbrains\.kotlin\.android"\s+version\s+")([^"]+)(")"#,
    })
}

fn pin(tool: &str, text: &str) -> String {
    pin_pattern(tool).captures(text).expect("a pin")[2].to_owned()
}

fn with_pin(tool: &str, text: &str, version: &str) -> String {
    pin_pattern(tool)
        .replace(text, format!("${{1}}{version}${{3}}"))
        .into_owned()
}

/// The next patch, so nothing here names a version that goes stale.
fn next_patch(version: &str) -> String {
    let (line, patch) = version.rsplit_once('.').expect("three numbers");
    let patch: u32 = patch.parse().expect("a number");
    format!("{line}.{}", patch + 1)
}

fn next_major(version: &str) -> String {
    let (major, _) = version.split_once('.').expect("three numbers");
    let major: u32 = major.parse().expect("a number");
    format!("{}.0.0", major + 1)
}

/// The pin file with `tool` one patch further.
fn bumped(tool: &str, text: &str) -> String {
    with_pin(tool, text, &next_patch(&pin(tool, text)))
}

fn content_guard(tool: &str, before: &str, after: &str) -> Outcome {
    let temp = TempDir::new();
    let before = temp.write("before", before);
    let after = temp.write("after", after);
    python(
        CONTENT_GUARD,
        &[
            "--kind",
            tool,
            "--before-file",
            &before,
            "--after-file",
            &after,
        ],
    )
}

#[test]
fn a_plain_bump_is_accepted() {
    for tool in TOOLS {
        let before = file(pin_file(tool));
        let outcome = content_guard(tool, &before, &bumped(tool, &before));
        outcome.succeeds();
        outcome.stdout.has("changes nothing else");
    }
}

/// The two share a file, so this is the case a list of files cannot catch.
#[test]
fn neither_of_agp_and_kotlin_can_move_the_other() {
    let settings = file(SETTINGS);
    let both = bumped("agp", &bumped("kotlin", &settings));
    refuses(
        &content_guard("agp", &settings, &both),
        "Kotlin Gradle plugin",
    );
    refuses(
        &content_guard("kotlin", &settings, &both),
        "Android Gradle Plugin",
    );
}

/// `text` with `from` replaced, once. Fails when it isn't there to replace.
#[track_caller]
fn tampered(text: &str, from: &str, to: &str) -> String {
    assert!(text.contains(from), "{from:?} is no longer in the file");
    text.replacen(from, to, 1)
}

#[test]
fn an_update_rewrites_one_version_and_nothing_else_of_settings_gradle() {
    let settings = file(SETTINGS);
    let bumped = bumped("agp", &settings);
    let comment = regex(r"(?m)^\s*//.*\n").find(&bumped).expect("a comment");
    for after in [
        // A reworded comment, and a deleted one.
        tampered(&bumped, comment.as_str().trim(), "// Anything goes now"),
        tampered(&bumped, comment.as_str(), ""),
        // An extra plugin.
        tampered(
            &bumped,
            "include \":app\"",
            "include \":app\"\ninclude \":evil\"",
        ),
        // Only whitespace.
        format!("{bumped}\n"),
        // Another repository to load plugins from.
        tampered(&bumped, "mavenCentral()", "maven { url \"https://evil\" }"),
    ] {
        refuses(&content_guard("agp", &settings, &after), "more than");
    }
}

#[test]
fn an_update_rewrites_one_version_and_nothing_else_of_the_gradle_wrapper() {
    let wrapper = file(WRAPPER);
    let bumped = bumped("gradle", &wrapper);
    for after in [
        tampered(&bumped, "distributionPath=", "distributionPath=x"),
        tampered(&bumped, "zipStorePath=", "zipStorePath=x"),
        tampered(
            &bumped,
            "distributionBase=GRADLE_USER_HOME",
            "distributionBase=SOMEWHERE_ELSE",
        ),
        format!("{bumped}\nnetworkTimeout=10000\n"),
        // The flavour of the distribution is not the updater's to change.
        tampered(&bumped, "-all.zip", "-bin.zip"),
    ] {
        content_guard("gradle", &wrapper, &after).exits(2);
    }
}

#[test]
fn the_guard_refuses_a_downgrade_a_major_and_a_prerelease_too() {
    for tool in TOOLS {
        let before = file(pin_file(tool));
        let current = pin(tool, &before);
        refuses(
            &content_guard(tool, &bumped(tool, &before), &before),
            "downgrade",
        );
        refuses(
            &content_guard(
                tool,
                &before,
                &with_pin(tool, &before, &next_major(&current)),
            ),
            "major",
        );
    }
    let settings = file(SETTINGS);
    let prerelease = format!("{}-RC2", next_patch(&pin("kotlin", &settings)));
    content_guard(
        "kotlin",
        &settings,
        &with_pin("kotlin", &settings, &prerelease),
    )
    .exits(2);
}

#[test]
fn a_file_with_no_pin_or_two_is_refused_not_guessed_at() {
    refuses(
        &content_guard("agp", "plugins {\n}\n", "plugins {\n  // nothing\n}\n"),
        "refusing to guess",
    );
    let doubled = pin_pattern("agp")
        .replace(
            &file(SETTINGS),
            "$0\n    id \"com.android.application\" version \"8.0.0\" apply false",
        )
        .into_owned();
    refuses(&content_guard("agp", &doubled, &doubled), "ambiguous");
}

// The writer, on a throwaway copy of the pin files.

struct Checkout(TempDir);

impl Checkout {
    fn new() -> Self {
        let temp = TempDir::new();
        for path in [SETTINGS, WRAPPER] {
            temp.write(path, &file(path));
        }
        Checkout(temp)
    }

    /// The same as a git repository, so the guards run as they do in CI:
    /// against a real diff.
    fn with_git() -> Self {
        let checkout = Checkout::new();
        checkout.git(&["init", "-q", "."]);
        checkout.git(&["add", "-A"]);
        checkout.git(&[
            "-c",
            "user.email=guardrails@example.invalid",
            "-c",
            "user.name=guardrails",
            "commit",
            "-qm",
            "fixture",
        ]);
        checkout
    }

    #[track_caller]
    fn git(&self, args: &[&str]) -> Text {
        let outcome = run(Command::new("git").args(["-C", self.0.path()]).args(args));
        outcome.succeeds();
        outcome.stdout
    }

    fn pin(&self, tool: &str) -> String {
        pin(tool, &self.0.read(pin_file(tool)))
    }

    fn write(&self, tool: &str, version: &str) -> Outcome {
        python(
            WRITER,
            &[
                "--tool",
                tool,
                "--version",
                version,
                "--repo-root",
                self.0.path(),
            ],
        )
    }

    #[track_caller]
    fn bump(&self, tool: &str) {
        self.write(tool, &next_patch(&self.pin(tool))).succeeds();
    }

    /// Both guards' answers on what changed since the commit.
    fn guards(&self, tool: &str) -> (Outcome, Outcome) {
        self.git(&["add", "-A"]);
        let changed = self.git(&["diff", "--cached", "--name-only", "HEAD"]);
        let paths: Vec<&str> = changed.lines().collect();
        let content = python(
            CONTENT_GUARD,
            &[
                "--kind",
                tool,
                "--base",
                "HEAD",
                "--repo-root",
                self.0.path(),
            ],
        );
        (file_guard(tool, &paths), content)
    }
}

/// The rest of the file, the other tool's pin included, is byte for byte what
/// it was.
#[test]
fn the_writer_moves_its_own_pin_and_leaves_the_rest_as_it_was() {
    for tool in TOOLS {
        let checkout = Checkout::new();
        let expected = bumped(tool, &file(pin_file(tool)));
        checkout.bump(tool);
        assert_eq!(&*checkout.0.read(pin_file(tool)), expected, "{tool}");
    }
}

#[test]
fn the_writer_refuses_every_other_version() {
    let current = pin("agp", &file(SETTINGS));
    let (major, _) = current.split_once('.').expect("three numbers");
    for (version, saying) in [
        // So running it again is quiet.
        (current.clone(), "already pinned"),
        (format!("{major}.0.0"), "downgrade"),
        (next_major(&current), "major"),
        (format!("{major}.99"), "MAJOR.MINOR.PATCH"),
        (format!("{major}.99.0-rc1"), "MAJOR.MINOR.PATCH"),
    ] {
        let checkout = Checkout::new();
        refuses(&checkout.write("agp", &version), saying);
        assert_eq!(&*checkout.0.read(SETTINGS), &*file(SETTINGS));
    }
}

#[test]
fn a_clean_update_passes_both_guards() {
    for tool in TOOLS {
        let checkout = Checkout::with_git();
        checkout.bump(tool);
        let (files, content) = checkout.guards(tool);
        files.succeeds();
        content.succeeds();
    }
}

#[test]
fn an_update_that_also_touches_another_file_is_caught_by_both() {
    for extra in [
        "lib/main.dart",
        "pubspec.yaml",
        "pubspec.lock",
        ".flutter-version",
        ".java-version",
        "metadata/io.github.thezupzup.linthra.yml",
        "fastlane/metadata/android/en-US/changelogs/201999.txt",
        "docs/release-notes/v0.2.1.md",
        "android/key.properties",
        "LICENSE",
        ".github/workflows/ci.yml",
    ] {
        let checkout = Checkout::with_git();
        checkout.bump("agp");
        checkout.0.write(extra, "# added by a guardrail test\n");
        let (files, content) = checkout.guards("agp");
        files.fails();
        content.fails();
        content.stderr.has(extra);
    }
}

/// The case the content guard exists for: only android/settings.gradle
/// changed, so the list of files is happy.
#[test]
fn an_agp_update_that_also_moves_kotlin_is_caught_by_the_content_guard() {
    let checkout = Checkout::with_git();
    checkout.bump("agp");
    checkout.bump("kotlin");
    let (files, content) = checkout.guards("agp");
    files.succeeds();
    content.fails();
    content.stderr.has("Kotlin Gradle plugin");
}

// The workflow.

fn workflow() -> Text {
    file(".github/workflows/android-toolchain-updates.yml")
}

/// The comparison must not live in YAML, where it cannot be tested offline.
/// Each tool needs its own reusable branch, on neither of the other updaters'.
#[test]
fn the_workflow_runs_the_script_weekly_or_by_hand_on_one_branch_per_tool() {
    workflow()
        .has_all(&[
            "schedule:",
            "cron:",
            "workflow_dispatch:",
            "scripts/check_android_toolchain_update.py",
            "UPDATE_BRANCH: toolchain/${{ matrix.tool }}",
        ])
        .lacks_all(&["UPDATE_BRANCH: deps/", "toolchain/flutter-sdk"]);
}

/// Writes are opted into per job. And with no SDK, no Gradle, no analyzer, no
/// formatter and no code generation, it has no way to "fix" the repo even if it
/// wanted to: a bump that breaks the build stays red for a human.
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
        .lacks_all(&[
            "setup-flutter",
            "setup-java",
            "dart format",
            "gradlew",
            "codex",
            "build_runner",
        ]);
}

fn pr_job() -> Text {
    workflow().job("toolchain-pr")
}

/// The target comes from the current major line, never the newest of all, and
/// is checked once more in case the job's inputs were tampered with. A week
/// with nothing to publish does not start the job.
#[test]
fn the_pr_job_proposes_the_newest_release_on_the_pinned_major() {
    pr_job()
        .has_all(&[
            "fromJSON(needs.check.outputs.pr_tools)",
            "needs.check.outputs.pr_tools != '[]'",
            "latest_in_current_major",
            "\"${TARGET%%.*}\" != \"${CURRENT%%.*}\"",
        ])
        .lacks("results)[matrix.tool].latest }}");
}

/// github.token cannot start CI on the PR it opens. A missing token fails the
/// run when there is something to publish, and never a quiet week; an issue
/// needs no CI and no token.
#[test]
fn the_pr_is_published_with_the_token_that_starts_ci() {
    pr_job()
        .has_all(&[
            "secrets.DEPENDENCY_UPDATE_TOKEN",
            "DEPENDENCY_UPDATE_TOKEN is required",
            "exit 1",
        ])
        .lacks("GH_TOKEN: ${{ github.token }}");
    for job in ["check", "major-issue"] {
        workflow().job(job).lacks("DEPENDENCY_UPDATE_TOKEN");
    }
}

/// Looked up on this tool's branch, or the three would fight over one PR.
#[test]
fn it_reuses_one_draft_pr_per_tool_against_main() {
    pr_job().has_all(&[
        "gh pr create",
        "--draft",
        "--base main",
        "--head \"$UPDATE_BRANCH\"",
        "--state open --json number",
        "gh pr edit",
    ]);
}

#[test]
fn running_it_again_with_the_same_target_pushes_nothing() {
    pr_job().has_all(&["branch_matches_target", "already proposes"]);
}

/// Ownership is decided by author *and* subject, and the subject's prefix is
/// per tool, so a human commit is foreign and so is a Kotlin commit on the AGP
/// branch.
#[test]
fn it_neither_pushes_over_other_commits_nor_rewinds_its_own() {
    pr_job().has_all(&[
        "--force-with-lease",
        "foreign",
        "\"$author\" == \"github-actions[bot]\"",
        "\"$subject_line\" == \"$subject_prefix\"*",
        "Refusing to rewind the open PR",
    ]);
}

/// Which files moved and what changed inside them, both before a commit exists.
#[test]
fn it_stages_one_file_and_checks_it_before_committing() {
    pr_job()
        .has_all(&[
            "check_dependency_update_files.sh --kind \"$TOOL\"",
            "check_toolchain_pin_diff.py --kind \"$TOOL\" --base HEAD",
            "git add -- \"$PIN_FILE\"",
        ])
        .lacks_all(&["git add -A", "git add .\n"]);
}

#[test]
fn the_pr_says_what_a_reviewer_needs() {
    pr_job().has_all(&[
        "Currently pinned",
        "Proposed",
        "Source",
        "confirmed",
        "Prereleases",
        "may be red",
        "Flutter compatibility",
        "F-Droid",
        "reproducib",
        "auto-merges",
        "#362",
    ]);
}

fn issue_job() -> Text {
    workflow().job("major-issue")
}

/// It does not even check the repository out.
#[test]
fn a_major_only_files_one_issue_per_tool() {
    issue_job()
        .has_all(&[
            "fromJSON(needs.check.outputs.issue_tools)",
            "needs.check.outputs.issue_tools != '[]'",
            "issues: write",
            "contents: read",
            "gh issue create",
            "gh issue edit",
            // Finds its own issue by title, or the maintainer gets a new one
            // every Monday, so the title is stable for a whole major line.
            "select(.title == env.TITLE)",
            "title=\"$LABEL ${major}.x is available",
        ])
        .lacks_all(&[
            "gh pr create",
            "git commit",
            "git push",
            "git checkout",
            "actions/checkout",
            "set_android_toolchain_pin",
        ]);
}

#[test]
fn the_issue_says_what_a_maintainer_needs_to_decide() {
    issue_job().has_all(&[
        "Currently pinned",
        "Newest stable",
        "Newest stable on the pinned major",
        "Source",
        "stays manual",
        "Flutter compatibility",
        "F-Droid",
        "reproduc",
        "#362",
        // The ordinary PR for the pinned major still happens.
        "tracked separately",
    ]);
}

/// Linthra still builds per-ABI version codes from the legacy variant API, and
/// a published version code can never be used again.
#[test]
fn an_agp_major_warns_about_the_legacy_variant_api() {
    issue_job().has_all(&[
        "\"$TOOL\" == \"agp\"",
        "applicationVariants",
        "versionCode",
        "F-Droid",
    ]);
}

// The boundary is checked again on the PR itself.

/// A prefix match would hold every human toolchain/* PR to one pin, and could
/// not tell which: #373 fixed exactly this for the Flutter SDK's branch. The
/// kind comes from the branch, so it cannot be widened, and the content guard
/// reads the PR's real diff.
#[test]
fn ci_guards_exactly_the_three_branches_with_both_guards() {
    file(".github/workflows/ci.yml")
        .has_all(&[
            "github.head_ref == 'toolchain/gradle'",
            "github.head_ref == 'toolchain/agp'",
            "github.head_ref == 'toolchain/kotlin'",
            "kind=\"${HEAD_REF#toolchain/}\"",
            "./scripts/check_dependency_update_files.sh --kind \"$kind\"",
            "scripts/check_toolchain_pin_diff.py",
            "--kind \"$kind\" --base \"$BASE_SHA\" --head HEAD",
        ])
        .lacks("startsWith(github.head_ref, 'toolchain/')");
}

#[test]
fn the_documentation_describes_every_updater() {
    file("docs/development/dependency-updates.md")
        .has_all(&[
            "android-toolchain-updates.yml",
            "check_android_toolchain_update.py",
            "check_toolchain_pin_diff.py",
            "set_android_toolchain_pin.py",
            "toolchain/gradle",
            "toolchain/agp",
            "toolchain/kotlin",
            "services.gradle.org/versions/all",
            "maven-metadata.xml",
            "DEPENDENCY_UPDATE_TOKEN",
            "applicationVariants",
            "F-Droid",
        ])
        // The five phases of #362, and the updaters before this one.
        .has_all(&["#363", "#364", "#370", "#373", "#362"])
        .has_all(&[
            "pubspec.lock",
            ".flutter-version",
            "flutter-sdk-updates.yml",
            "dart-dependency-updates.yml",
            "dependabot.yml",
        ])
        .lacks("The rest of the toolchain - Gradle, AGP, Kotlin and the JDK - is not automated");
}
