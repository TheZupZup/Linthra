//! Keeps docs/distribution/flatpak/flathub-update-process.md honest (#453).
//!
//! A maintainer follows it command by command on the day of a release, and it
//! rots silently: rename a script, move a doc, and it still reads fine while
//! telling someone to run something that no longer exists. So every path it
//! names has to exist, and the pages that should point at it have to.

use std::collections::BTreeSet;

use linthra_guardrails::{file, regex, repo_path, Text};

const FOLDER: &str = "docs/distribution/flatpak";

fn doc() -> Text {
    file(&format!("{FOLDER}/flathub-update-process.md"))
}

#[test]
fn every_repository_path_the_walkthrough_names_exists() {
    let doc = doc();
    let named = doc.values(&regex(
        r"((?:scripts|test/tooling|linux/packaging|flatpak)/[\w./-]*\w)",
    ));
    assert!(!named.is_empty());

    let missing: BTreeSet<&str> = named
        .into_iter()
        // What the walkthrough builds as it goes, not committed files.
        .filter(|path| {
            !path.starts_with("flatpak/repo-ci") && !path.starts_with("flatpak/flatpak-builder-ci")
        })
        .filter(|path| !repo_path(path).exists())
        .collect();
    assert_eq!(missing, BTreeSet::new(), "named but not in the repository");
}

#[test]
fn every_relative_link_resolves() {
    let doc = doc();
    let broken: BTreeSet<&str> = doc
        .values(&regex(r"\]\(([^)#:\s]+)(?:#[^)]*)?\)"))
        .into_iter()
        // Relative to the doc's own folder, as GitHub resolves it.
        .filter(|target| !repo_path(FOLDER).join(target).exists())
        .collect();
    assert_eq!(broken, BTreeSet::new());
}

#[test]
fn the_release_process_the_docs_index_and_the_packaging_readme_lead_to_it() {
    for page in [
        "docs/distribution/release-process.md",
        "docs/README.md",
        "flatpak/README.md",
    ] {
        file(page).has("flathub-update-process.md");
    }
}

/// #453 asks for the #452 tooling to be referenced rather than re-explained.
#[test]
fn it_names_the_version_sync_tooling_the_release_depends_on() {
    doc().has_all(&[
        "scripts/prepare_release_bump.py",
        "scripts/check_release_metadata_sync.py",
    ]);
}

#[test]
fn it_stays_honest_that_nothing_is_auto_merged_or_auto_pushed() {
    doc().has_all(&[
        "Nothing here is auto-merged",
        "No credentials from this repository are involved",
    ]);
}
