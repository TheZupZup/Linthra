//! `scripts/prepare_release_bump.py`, which prepare-release-bump.yml calls to
//! bump pubspec.yaml, lib/core/app_info.dart, the Fastlane changelog, the
//! F-Droid metadata's current version and the AppStream release entry. It has
//! its own copy of the version encoding, which must agree with
//! `src/version.rs` forever.

use linthra_guardrails::{file, python, regex, version, Outcome, TempDir, Text};

/// A tag of each kind.
pub const TAGS: [&str; 8] = [
    "v0.1.0-alpha.16",
    "v0.1.0-alpha.32",
    "v0.1.0-alpha.36",
    "v0.1.0-alpha.37",
    "v0.1.0-beta.1",
    "v0.1.0-rc.1",
    "v0.1.0",
    "v1.2.3",
];

const FDROID: &str = "metadata/io.github.thezupzup.linthra.yml";
const METAINFO: &str = "linux/packaging/io.github.thezupzup.linthra.metainfo.xml";
/// The changelog of 0.1.0-alpha.37, the release most of these prepare.
const CHANGELOG: &str = "fastlane/metadata/android/en-US/changelogs/100037.txt";

/// lib/core/app_info.dart, as far as the release scripts read it.
pub fn app_info(version: &str) -> String {
    format!(
        "abstract final class AppInfo {{\n  \
         static const String _devVersionName = '{version}';\n}}\n"
    )
}

/// What the script reads and writes of the repository, on 0.1.0-alpha.36.
struct Repo(TempDir);

impl Repo {
    fn new() -> Self {
        let temp = TempDir::new();
        temp.create_dir("fastlane/metadata/android/en-US/changelogs");
        temp.write(
            "pubspec.yaml",
            "name: linthra\nversion: 0.1.0-alpha.36+100036\n",
        );
        temp.write("lib/core/app_info.dart", &app_info("0.1.0-alpha.36"));
        Repo(temp)
    }

    fn with(self, path: &str, body: &str) -> Self {
        self.0.write(path, body);
        self
    }

    fn bump(&self, version: &str, options: &[&str]) -> Outcome {
        let mut args = vec![version, "--repo-root", self.0.path()];
        args.extend(options);
        python("scripts/prepare_release_bump.py", &args)
    }

    /// The bump works, and `path` reads like this after it.
    #[track_caller]
    fn after(&self, version: &str, options: &[&str], path: &str) -> Text {
        self.bump(version, options).succeeds();
        self.0.read(path)
    }

    /// The bump is refused, saying this.
    #[track_caller]
    fn refuses(&self, version: &str, options: &[&str]) -> Text {
        let outcome = self.bump(version, options);
        outcome.fails();
        outcome.stderr
    }
}

#[test]
fn it_encodes_a_version_as_the_reference_does_and_only_once() {
    for tag in TAGS {
        let expected = version::from_tag(tag).expect(tag);
        let repo = Repo::new()
            .with(
                "pubspec.yaml",
                "name: linthra\nversion: 0.1.0-alpha.1+100001\n",
            )
            .with("lib/core/app_info.dart", &app_info("0.1.0-alpha.1"));
        repo.after(&expected.name, &[], "pubspec.yaml")
            .has(&format!("version: {}+{}", expected.name, expected.code));

        let again = repo.bump(&expected.name, &[]);
        again.succeeds();
        again.stdout.has("No files changed");
    }
}

// What it edits.

#[test]
fn pubspec_keeps_the_blank_lines_around_its_version() {
    Repo::new()
        .with(
            "pubspec.yaml",
            "name: linthra\n# A comment.\nversion: 0.1.0-alpha.36+100036\n\n\
             environment:\n  sdk: \">=3.6.0 <4.0.0\"\n",
        )
        .after("0.1.0-alpha.37", &[], "pubspec.yaml")
        .has("version: 0.1.0-alpha.37+100037\n\nenvironment:");
}

#[test]
fn the_apps_version_is_updated() {
    Repo::new()
        .after("0.1.0-alpha.37", &[], "lib/core/app_info.dart")
        .has("_devVersionName = '0.1.0-alpha.37'")
        .lacks("'0.1.0-alpha.36'");
}

#[test]
fn an_app_info_it_cannot_update_safely_is_refused() {
    Repo::new()
        .with(
            "lib/core/app_info.dart",
            "abstract final class AppInfo {\n  // _devVersionName intentionally missing.\n}\n",
        )
        .refuses("0.1.0-alpha.37", &[])
        .has_all(&["Could not find `_devVersionName", "Refusing to guess"]);
}

#[test]
fn a_changelog_is_written_with_a_maintenance_default() {
    Repo::new()
        .after("0.1.0-alpha.37", &[], CHANGELOG)
        .has_all(&["Linthra 0.1.0-alpha.37", "Still an alpha"]);
}

#[test]
fn a_changelog_given_by_hand_is_what_is_written() {
    let written = Repo::new().after(
        "0.1.0-alpha.37",
        &["--changelog", "Hand-written notes."],
        CHANGELOG,
    );
    assert_eq!(written.trim(), "Hand-written notes.");
}

#[test]
fn an_existing_changelog_is_overwritten_only_when_forced() {
    let repo = Repo::new().with(CHANGELOG, "hand-edited content\n");
    repo.refuses("0.1.0-alpha.37", &["--changelog", "overwrite please"])
        .has_all(&["Changelog already exists", "--force-changelog"]);
    assert_eq!(&*repo.0.read(CHANGELOG), "hand-edited content\n");

    let forced = repo.after(
        "0.1.0-alpha.37",
        &["--changelog", "new content", "--force-changelog"],
        CHANGELOG,
    );
    assert_eq!(forced.trim(), "new content");
}

/// The partial bump: the notes were written by hand, and something else (here
/// the F-Droid code) still has to be brought into line.
#[test]
fn keep_changelog_leaves_written_notes_and_still_fixes_the_rest() {
    let repo = Repo::new()
        .with(
            "pubspec.yaml",
            "name: linthra\nversion: 0.1.0-alpha.37+100037\n",
        )
        .with("lib/core/app_info.dart", &app_info("0.1.0-alpha.37"))
        .with(
            FDROID,
            "Name: Linthra\nCurrentVersion: 0.1.0-alpha.36\nCurrentVersionCode: 100036\n",
        )
        .with(CHANGELOG, "Hand-written release notes.\n");
    repo.after("0.1.0-alpha.37", &["--keep-changelog"], FDROID)
        .has("CurrentVersionCode: 100037");
    assert_eq!(&*repo.0.read(CHANGELOG), "Hand-written release notes.\n");
}

#[test]
fn keep_changelog_still_writes_one_that_is_not_there_yet() {
    let repo = Repo::new();
    repo.bump("0.1.0-alpha.37", &["--keep-changelog"])
        .succeeds();
    assert!(repo.0.exists(CHANGELOG));
}

#[test]
fn fdroids_current_version_is_updated_and_its_builds_are_left_alone() {
    Repo::new()
        .with(
            FDROID,
            "Name: Linthra\nCurrentVersion: 0.1.0-alpha.36\nCurrentVersionCode: 100036\n\
             Builds:\n  - versionName: 0.1.0-alpha.30\n    versionCode: 100030\n",
        )
        .after("0.1.0-alpha.37", &[], FDROID)
        .has_all(&[
            "CurrentVersion: 0.1.0-alpha.37",
            "CurrentVersionCode: 100037",
            "versionName: 0.1.0-alpha.30",
            "versionCode: 100030",
        ]);
}

/// F-Droid builds one APK per ABI, each with its own code, and wants the
/// highest of them.
#[test]
fn fdroids_current_version_code_is_the_highest_of_its_split_builds() {
    Repo::new()
        .with(
            FDROID,
            "Name: Linthra\nCurrentVersion: 0.2.1\nCurrentVersionCode: 2019993\n\
             VercodeOperation:\n  - \"%c*10 + 1\"\n  - \"%c*10 + 2\"\n  - \"%c*10 + 3\"\n\
             Builds:\n  - versionName: 0.2.1\n    versionCode: 2019991\n",
        )
        .after("0.2.2", &["--changelog", "Notes."], FDROID)
        .has_all(&[
            "CurrentVersion: 0.2.2",
            "CurrentVersionCode: 2029993",
            "  - \"%c*10 + 1\"",
            "  - \"%c*10 + 2\"",
            "  - \"%c*10 + 3\"",
            "versionName: 0.2.1",
            "versionCode: 2019991",
        ]);
}

#[test]
fn a_version_code_rule_it_does_not_know_is_refused() {
    Repo::new()
        .with(
            FDROID,
            "Name: Linthra\nCurrentVersion: 0.2.1\nCurrentVersionCode: 2019993\n\
             VercodeOperation:\n  - \"%c**2\"\n",
        )
        .refuses("0.2.2", &["--changelog", "Notes."])
        .has_all(&[
            "Unsupported F-Droid VercodeOperation",
            "refusing to guess CurrentVersionCode",
        ]);
}

#[test]
fn store_files_that_are_not_there_are_not_created() {
    let repo = Repo::new();
    repo.bump("0.1.0-alpha.37", &[]).succeeds();
    assert!(!repo.0.exists(FDROID));
    assert!(!repo.0.exists(METAINFO));
}

// The AppStream release entry (#452), which software centres and Flathub read.
// Left behind, it advertises the previous release for the build the user just
// installed.

const LISTING: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
    <component type=\"desktop-application\">\n  \
    <id>io.github.thezupzup.linthra</id>\n  \
    <releases>\n    \
    <release version=\"0.1.0-alpha.36\" date=\"2026-09-06\" type=\"development\"/>\n  \
    </releases>\n\
    </component>\n";

const DATED: [&str; 2] = ["--release-date", "2026-09-09"];

fn listed() -> Repo {
    Repo::new().with(METAINFO, LISTING)
}

#[test]
fn the_new_release_is_the_newest_entry_and_the_previous_one_is_kept() {
    listed()
        .after("0.1.0-alpha.37", &DATED, METAINFO)
        .has("<release version=\"0.1.0-alpha.37\" date=\"2026-09-09\" type=\"development\"/>")
        .has_in_order(&["0.1.0-alpha.37", "0.1.0-alpha.36"])
        .has("date=\"2026-09-06\"");
}

#[test]
fn a_stable_release_is_marked_as_stable() {
    listed()
        .after("1.0.0", &DATED, METAINFO)
        .has("<release version=\"1.0.0\" date=\"2026-09-09\"/>");
}

#[test]
fn the_same_bump_twice_does_not_duplicate_the_entry() {
    let repo = listed();
    repo.bump("0.1.0-alpha.37", &DATED).succeeds();
    repo.after("0.1.0-alpha.37", &DATED, METAINFO)
        .has_times("0.1.0-alpha.37", 1);
}

#[test]
fn an_existing_entry_takes_the_date_it_is_given() {
    listed()
        .after("0.1.0-alpha.36", &DATED, METAINFO)
        .has("date=\"2026-09-09\"")
        .lacks("date=\"2026-09-06\"")
        .has_times("0.1.0-alpha.36", 1);
}

/// The prepare workflow passes no --release-date unless it is given one, so a
/// retry the next day must not rewrite release history.
#[test]
fn an_existing_entry_keeps_its_date_when_the_bump_is_run_again() {
    listed()
        .after("0.1.0-alpha.36", &["--keep-changelog"], METAINFO)
        .has("date=\"2026-09-06\"");
}

/// AppStream allows elements inside a `<release>`. Only the opening tag is
/// rewritten: replacing the element would orphan them, and `</release>`.
#[test]
fn an_entry_that_holds_a_description_keeps_it() {
    let described = LISTING.replace(
        "type=\"development\"/>\n",
        "type=\"development\">\n      <description>\n        \
         <p>Folder browsing, and a calmer queue.</p>\n      </description>\n    </release>\n",
    );
    let after = Repo::new().with(METAINFO, &described).after(
        "0.1.0-alpha.36",
        &["--release-date", "2026-09-09", "--keep-changelog"],
        METAINFO,
    );
    after
        .has_all(&[
            "<p>Folder browsing, and a calmer queue.</p>",
            "date=\"2026-09-09\"",
        ])
        .lacks("type=\"development\"/>");
    let opened = regex(r"<release\b[^>]*[^/]>").find_iter(&after).count();
    let closed = regex(r"</release\s*>").find_iter(&after).count();
    assert_eq!((opened, closed), (1, 1), "unbalanced tags:\n{}", &*after);
}

#[test]
fn a_listing_with_no_releases_block_is_refused() {
    Repo::new()
        .with(
            METAINFO,
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
             <component type=\"desktop-application\">\n  \
             <id>io.github.thezupzup.linthra</id>\n</component>\n",
        )
        .refuses("0.1.0-alpha.37", &[])
        .has("<releases>");
}

#[test]
fn a_malformed_release_date_is_refused() {
    listed()
        .refuses("0.1.0-alpha.37", &["--release-date", "09/09/2026"])
        .has("Malformed release date");
}

// What it refuses to start from.

#[test]
fn a_version_that_is_not_one_is_refused() {
    for (version, problem) in [
        ("v0.1.0-alpha.37", "must not start with \"v\""),
        ("0.1.0-alpha.37+100037", "\"+versionCode\""),
        ("1.2", "Malformed release tag"),
        ("1.2.3-preview.1", "Malformed release tag"),
        ("0.100.0", "Minor version 100"),
    ] {
        Repo::new().refuses(version, &[]).has(problem);
    }
}

#[test]
fn options_that_contradict_each_other_are_refused() {
    let repo = Repo::new();
    repo.refuses("0.1.0-alpha.37", &["--keep-changelog", "--force-changelog"])
        .has("contradict each other");
    repo.refuses(
        "0.1.0-alpha.37",
        &["--keep-changelog", "--changelog", "text"],
    )
    .has("would be ignored");
}

/// The workflow is how the script is normally run, so an option it has is only
/// real once the workflow can pass it. Without a date, the AppStream entry
/// records the day the workflow ran (#452).
#[test]
fn the_workflow_forwards_what_the_script_needs() {
    file(".github/workflows/prepare-release-bump.yml").has_all(&[
        "release_date:",
        "RELEASE_DATE: ${{ inputs.release_date }}",
        "args+=(\"--release-date\" \"$RELEASE_DATE\")",
        // The AppStream file is committed with the rest of the bump.
        "linux/packaging",
    ]);
}
