//! Guards Linthra's current license declarations against metadata drift.
//!
//! Historical releases and docs/licenses/MPL-2.0.txt intentionally remain MPL.
//! F-Droid's metadata moved to AGPL-3.0-or-later with v0.2.5, the first release
//! cut from an AGPL commit (docs/audits/license-transition.md); its historical
//! `Builds` entries keep naming their own versions and are not relabelled.

use linthra_guardrails::{file, Text};

const CURRENT: &str = "AGPL-3.0-or-later";
const AGPL: &str = "GNU AFFERO GENERAL PUBLIC LICENSE";
const MPL: &str = "Mozilla Public License Version 2.0";

/// How many of the text's lines say exactly `expected`.
fn count(text: &Text, expected: &str) -> usize {
    text.split('\n')
        .filter(|line| line.trim_end() == expected)
        .count()
}

fn fdroid() -> Text {
    file("metadata/io.github.thezupzup.linthra.yml")
}

#[test]
fn fdroid_metadata_names_the_current_license() {
    assert_eq!(count(&fdroid(), &format!("License: {CURRENT}")), 1);
    assert_eq!(count(&fdroid(), "License: MPL-2.0"), 0);
}

/// They record the versions F-Droid actually built. Advancing CurrentVersion
/// must not rewrite them.
#[test]
fn fdroid_metadata_does_not_relabel_its_historical_builds() {
    fdroid().has("versionName: 0.1.0-alpha.40");
}

#[test]
fn rust_metadata_keeps_the_current_license() {
    for manifest in ["native/linthra_core/Cargo.toml", "test/tooling/Cargo.toml"] {
        assert_eq!(
            count(&file(manifest), &format!("license = \"{CURRENT}\"")),
            1,
            "{manifest}"
        );
    }
}

#[test]
fn the_about_page_shows_the_current_license() {
    // Its label lives in the English strings.
    let screen = file("lib/features/settings/hub/about_screen.dart");
    let strings = file("lib/l10n/app_en.arb");
    strings.has(&format!("License ({CURRENT})"));
    for text in [screen, strings] {
        text.lacks("License (MPL-2.0)");
    }
}

#[test]
fn the_readme_and_the_contribution_terms_keep_the_current_license() {
    for page in ["README.md", "CONTRIBUTING.md"] {
        file(page).has(&format!("[{CURRENT}](./LICENSE)"));
    }
}

#[test]
fn the_android_store_description_names_the_gnu_agpl() {
    file("fastlane/metadata/android/en-US/full_description.txt")
        .has("GNU Affero General Public License v3.0 or later");
}

#[test]
fn the_top_level_license_is_the_agpl_v3() {
    file("LICENSE")
        .has_all(&[
            AGPL,
            "Version 3, 19 November 2007",
            "Remote Network Interaction",
        ])
        .lacks(MPL);
}

#[test]
fn the_historical_mpl_text_is_preserved() {
    file("docs/licenses/MPL-2.0.txt").has(MPL).lacks(AGPL);
}
