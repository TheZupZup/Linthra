//! The Flathub metadata rules that can be checked without building anything
//! (#449).
//!
//! `flatpak-builder-lint` is the authority, and CI runs it, but it needs a
//! 90-minute build for two of its three modes. These are the few of Flathub's
//! quality guidelines that are stable, textual and cheap, so a regression is
//! caught on the PR that causes it rather than in a submission review.

use linthra_guardrails::{file, regex, root, Text};

/// Without its comments: the header explains the rules below and names the very
/// tags it explains, so a search for `<summary>` would start inside the prose.
fn metainfo() -> Text {
    let source = file("linux/packaging/io.github.thezupzup.linthra.metainfo.xml");
    Text::new(
        source.name(),
        regex("(?s)<!--.*?-->").replace_all(&source, ""),
    )
}

fn desktop() -> Text {
    file("linux/packaging/io.github.thezupzup.linthra.desktop")
}

fn workflow() -> Text {
    file(".github/workflows/flatpak-build.yml")
}

/// `xml` as a reader sees it: `&amp;` is one character on screen, and counting
/// its five would fail a valid summary near Flathub's limit.
///
/// One pass, no chaining: `&#38;lt;` renders as the text `&lt;`, and decoding
/// numbers and then names would turn it into `<` and count too few characters,
/// which lets an overlong summary through.
fn rendered(xml: &str) -> String {
    regex("&(?:#(x[0-9a-fA-F]+|[0-9]+)|(lt|gt|quot|apos|amp));")
        .replace_all(xml, |found: &regex::Captures| {
            let decoded = match (found.get(1), found.get(2)) {
                (Some(digits), _) => {
                    let digits = digits.as_str();
                    let code = match digits.strip_prefix('x') {
                        Some(hex) => u32::from_str_radix(hex, 16),
                        None => digits.parse(),
                    };
                    code.ok().and_then(char::from_u32)
                }
                (None, Some(name)) => Some(match name.as_str() {
                    "lt" => '<',
                    "gt" => '>',
                    "quot" => '"',
                    "apos" => '\'',
                    _ => '&',
                }),
                (None, None) => None,
            };
            // What can't be decoded stays as it is written.
            decoded.map_or_else(|| found[0].to_owned(), String::from)
        })
        .into_owned()
}

#[track_caller]
fn tag(name: &str) -> String {
    let metainfo = metainfo();
    let raw = metainfo.value(&regex(&format!("(?s)<{name}>(.*?)</{name}>")));
    rendered(raw.trim())
}

#[test]
fn text_is_measured_as_a_reader_sees_it() {
    assert_eq!(rendered("Rock &amp; roll"), "Rock & roll");
    assert_eq!(rendered("&#38;lt; &#x41;"), "&lt; A");
    assert_eq!(rendered("&#x110000; &nbsp;"), "&#x110000; &nbsp;");
}

/// Flathub's limit, not AppStream's (which allows about 90): a software centre
/// shows it on one line beside the name.
#[test]
fn the_summary_is_at_most_35_characters() {
    let summary = tag("summary");
    assert!(summary.chars().count() <= 35, "{summary}");
}

#[test]
fn the_name_is_at_most_20_characters() {
    let name = tag("name");
    assert!(name.chars().count() <= 20, "{name}");
}

#[test]
fn neither_ends_in_a_period() {
    for text in [tag("summary"), tag("name")] {
        assert!(!text.ends_with('.'), "{text}");
    }
}

/// "Linthra, a music player" wastes the line: the name is shown right next to
/// it.
#[test]
fn the_summary_neither_starts_with_an_article_nor_repeats_the_app_name() {
    let summary = tag("summary").to_lowercase();
    for article in ["a ", "an ", "the "] {
        assert!(!summary.starts_with(article), "{summary}");
    }
    assert!(!summary.contains("linthra"), "{summary}");
}

/// Each is a hard requirement for a Flathub listing: no id, no listing; no
/// licence, no build; no rating, no age gate; no launchable, an app a software
/// centre will not offer to open.
#[test]
fn the_metainfo_carries_what_a_listing_needs() {
    metainfo().has_all(&[
        "<id>io.github.thezupzup.linthra</id>",
        "<metadata_license>",
        "<project_license>",
        "<content_rating type=\"oars-1.1\"",
        "<launchable type=\"desktop-id\">io.github.thezupzup.linthra.desktop</launchable>",
        "<url type=\"homepage\">",
        "<url type=\"bugtracker\">",
        "<developer id=",
    ]);
}

#[test]
fn every_release_entry_carries_a_version_and_a_date() {
    let metainfo = metainfo();
    let releases = metainfo.values(&regex(r"(<release\b[^>]*>)"));
    assert!(!releases.is_empty(), "a listing needs a release history");
    for release in releases {
        Text::new("a release", release).has_all(&["version=\"", "date=\""]);
    }
}

/// The icon has to be an icon-theme name equal to the app id, or the exported
/// icon does not resolve inside the sandbox.
#[test]
fn the_desktop_entry_opens_the_app_and_shows_in_a_launcher() {
    desktop()
        .has_all(&[
            "Terminal=false",
            "StartupWMClass=io.github.thezupzup.linthra",
            "Icon=io.github.thezupzup.linthra",
        ])
        .lacks_all(&["NoDisplay=true", "Hidden=true"]);
}

// The listing describes the Linux app that ships, not everything the code can
// do (#450). A feature reaches it only after it has been run on Linux.

fn description() -> Text {
    Text::new("the description", tag("description").to_lowercase())
}

#[test]
fn no_streaming_provider_is_advertised() {
    description()
        .because(
            "nobody has signed in to a server from the installed Flatpak and played a track. \
             Validate it first, then claim it",
        )
        .lacks_all(&["jellyfin", "navidrome", "subsonic", "plex"]);
}

#[test]
fn no_android_only_feature_is_advertised() {
    description()
        .because("it does not exist on Linux")
        .lacks_all(&["chromecast", "android auto", "share sheet"]);
}

/// A branch in the address would let a later commit change the pictures of a
/// listing that is already published.
#[test]
fn every_screenshot_is_a_committed_file_at_a_fixed_commit() {
    let metainfo = metainfo();
    let images = metainfo.values(&regex(r"<image[^>]*>([^<]*)</image>"));
    assert!(!images.is_empty(), "Flathub refuses a listing without any");
    let pinned = regex(
        r"^https://raw\.githubusercontent\.com/TheZupZup/Linthra/[0-9a-f]{40}/(docs/screenshots/[a-z-]+\.png)$",
    );
    for image in &images {
        let path = pinned.captures(image).unwrap_or_else(|| panic!("{image}"));
        assert!(root().join(&path[1]).is_file(), "{image}");
    }
    assert_eq!(metainfo.values(&regex("(<caption>)")).len(), images.len());
    metainfo.has("<screenshot type=\"default\">");
}

/// Keywords are what a software centre searches.
#[test]
fn the_listing_is_searchable() {
    metainfo().has_all(&["<keywords>", "<keyword>music</keyword>"]);
}

// The lint runner.

#[test]
fn ci_installs_the_linter_and_gates_on_all_three_modes() {
    workflow().has_all(&[
        "flatpak install --user -y flathub org.flatpak.Builder",
        "--manifest flatpak/io.github.thezupzup.linthra.yml",
        "--builddir flatpak/flatpak-builder-ci",
        "--repo flatpak/repo-ci",
    ]);
}

/// A failed step ends the job, so a lint ahead of the launch smoke would stop
/// the package being installed and launched at all.
#[test]
fn the_launch_smoke_runs_before_the_lints_that_need_a_build() {
    workflow().has_in_order(&[
        "- name: Install and launch packaged Flatpak",
        "- name: Lint the AppStream catalogue",
        "- name: Lint the exported repository",
    ]);
}

/// #456 requires an empty exceptions file. The first entry should have to
/// change this test, in a diff a reviewer reads.
#[test]
fn no_linter_finding_is_excepted() {
    file("flatpak/flathub-lint-exceptions.json").has("\"exceptions\": {}");
}
