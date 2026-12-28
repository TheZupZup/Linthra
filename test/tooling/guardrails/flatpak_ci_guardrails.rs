use linthra_guardrails::{file, Text};

fn workflow() -> Text {
    file(".github/workflows/flatpak-build.yml")
}

fn publish() -> Text {
    file(".github/workflows/publish-stable-release.yml")
}

/// The elevation exists exactly once, and belongs to the job that only exists
/// for a validated release tag, never to the build job every fork PR runs
/// third-party build code in. The one secret, the update signing key, is the
/// same job's (#618).
#[test]
fn it_stays_read_only_and_fork_safe() {
    let workflow = workflow();
    workflow.has("permissions:\n  contents: read");

    let (before, rest) = workflow
        .split_once("\n  package-flatpak-release:\n")
        .expect("the release packaging job");
    let (release, after) = rest
        .split_once("\n  sandbox-smokes:\n")
        .expect("the sandbox smokes job");
    Text::new("the build job", before).lacks("secrets.");
    Text::new("the sandbox smokes job", after).lacks("secrets.");
    Text::new("the release packaging job", release)
        .has_times("secrets.", 1)
        .has("secrets.FLATPAK_GPG_PRIVATE_KEY");

    // The permission line itself, at job indentation: prose about it in a
    // comment is not an elevation.
    workflow
        .has_times("\n      contents: write\n", 1)
        .because("only the gated release packaging job may write to a Release")
        .has(
            "    if: ${{ needs.build-flatpak.outputs.is_release_build == 'true' }}\n    \
             runs-on: ubuntu-24.04\n    permissions:\n      contents: write",
        );
}

#[test]
fn it_does_not_depend_on_a_restored_build_cache() {
    workflow()
        .has_all(&["--disable-cache", "--force-clean"])
        .lacks("actions/cache@");
}

/// A single bad response from a source host used to fail the whole run: main
/// died on libplacebo when code.videolan.org answered with an error page. The
/// prefetch retries the downloads without becoming a gate of its own, so the
/// build step stays the one place a real source problem is reported.
#[test]
fn it_retries_source_downloads_without_gating_on_them() {
    workflow().has_all(&[
        "--download-only",
        "for attempt in 1 2 3; do",
        "echo \"::warning::Prefetch did not complete; the build step downloads the rest.\"",
    ]);
}

#[test]
fn it_installs_the_manifests_dependencies_and_builds_the_real_package() {
    workflow().has_all(&[
        "--install-deps-from=flathub",
        "--install-deps-only",
        "--repo=repo-ci",
        "io.github.thezupzup.linthra.yml",
        "flatpak build-update-repo repo-ci",
    ]);
}

/// The job installs its host tools with --no-install-recommends, so what a
/// dependency merely recommends has to be named. elfutils is the one that bit:
/// without its `eu-strip` the build dies on the first native module.
#[test]
fn it_installs_the_host_tools_the_build_and_the_smoke_need() {
    let workflow = workflow();
    for package in [
        // appstreamcli, for the metainfo validation step.
        "appstream",
        // desktop-file-validate, for the desktop entry.
        "desktop-file-utils",
        // eu-strip and eu-elfcompress, which split debug symbols out of every
        // module.
        "elfutils",
        "flatpak-builder",
        // The gdk-pixbuf SVG loader, without which the appstreamcli compose
        // run at finish time cannot read the scalable app icon.
        "librsvg2-common",
        // Unpacks a built .flatpak bundle, to check it before a Release.
        "ostree",
        // xwininfo and xprop, which the launch smoke reads window identity
        // with.
        "x11-utils",
        // The headless display and session bus the smoke launches into.
        "xvfb",
        "dbus-x11",
    ] {
        // A continuation line, or the last entry of the list.
        let listed = [" \\\n", "\n"]
            .iter()
            .any(|end| workflow.contains(&format!("            {package}{end}")));
        assert!(listed, "missing host package: {package}");
    }
}

#[test]
fn packaging_changes_trigger_it() {
    workflow().has_all(&[
        "'flatpak/**'",
        "'linux/packaging/**'",
        "'linux/CMakeLists.txt'",
        "'linux/runner/**'",
        "'pubspec.lock'",
        "'.flutter-version'",
        "'third_party/**'",
        "'tool/branding/linthra_icon.svg'",
        // How a release bundle is named or checked is packaging too.
        "'scripts/flatpak_bundle.py'",
        "'test/tooling/flatpak_bundle_test.py'",
    ]);
}

// The release path (#618): the bundle a Linux user downloads from a GitHub
// Release instead of extracting the native tarball.

/// A tag reaches a file name and a public upload, so its shape and the Release
/// existing are both checked before anything is built, as in
/// linux-desktop-build.yml.
#[test]
fn a_release_build_only_runs_for_a_validated_existing_release_tag() {
    workflow().has_all(&[
        "      release_tag:",
        r"^v[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$",
        "gh release view \"$RELEASE_TAG_INPUT\"",
        "ref: ${{ steps.resolve.outputs.ref }}",
    ]);
}

/// The bundle is built from the released commit, not from whatever main is at
/// dispatch time, and a build that disagrees with the repository's own version
/// fails before a version number reaches an artifact name.
#[test]
fn a_release_build_verifies_the_release_metadata_at_the_tag() {
    workflow().has_all(&[
        "./scripts/release_preflight.sh \"$RELEASE_TAG\"",
        "check_release_metadata_sync.py --tag \"$RELEASE_TAG\"",
    ]);
}

/// Exported from the repository this same job built, launched and verified,
/// never rebuilt, so it cannot drift from what was tested. Installing it has
/// to be able to fetch the runtime.
#[test]
fn the_bundle_is_exported_from_the_repository_this_job_built() {
    workflow().has_all(&[
        "flatpak build-bundle",
        "            repo-ci \\\n",
        "flatpak_bundle.py name",
        "--runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo",
    ]);
}

/// The way a user installs it, rather than only the repository it came from.
#[test]
fn the_standalone_bundle_is_installed_and_launched() {
    workflow().has("bash ../scripts/flatpak_launch_smoke.sh \"$BUNDLE_NAME\"");
}

/// The Release is already public when the bundle is uploaded. These are the
/// packaging job's own checks, on the copy it downloaded, not the build job's
/// earlier one.
#[test]
fn the_bundle_is_verified_before_it_is_attached_to_the_release() {
    workflow().has_in_order(&[
        ".release-tooling/scripts/flatpak_bundle.py verify",
        ".release-tooling/scripts/verify_release_containment.py",
        "gh release upload",
    ]);
}

/// A dispatched run shares github.ref (main) with every push to main, so
/// without its own group a merge would cancel the build the Release waits for.
#[test]
fn a_release_build_is_not_cancelled_by_an_unrelated_push_to_main() {
    workflow().has_all(&[
        "flatpak-build-${{ inputs.release_tag ||",
        "cancel-in-progress: ${{ !inputs.release_tag }}",
    ]);
}

/// What is checked and uploaded is the signed bundle, not the one it was made
/// from.
#[test]
fn the_release_bundle_is_signed_before_it_is_verified() {
    workflow().has_in_order(&[
        "scripts/flatpak_updates.sh bundle",
        "name: Verify the downloaded bundle",
    ]);
}

#[test]
fn the_update_path_itself_is_exercised() {
    workflow().has("bash scripts/flatpak_updates_smoke.sh");
}

// The stable release.

#[test]
fn a_stable_release_offers_the_update_only_once_the_assets_are_verified() {
    publish().has_in_order(&["\"$assets\"/*.flatpak", "gh workflow run publish-site.yml"]);
}

#[test]
fn a_stable_release_dispatches_the_flatpak_build_at_the_tag_and_waits_for_it() {
    publish().has_all(&[
        "gh workflow run flatpak-build.yml",
        "-f release_tag=\"$RELEASE_TAG\"",
        "RUN_ID: ${{ steps.dispatch-flatpak.outputs.run_id }}",
        "--exit-status",
    ]);
}

/// Never published and verified with the bundle missing, and its name comes
/// from the helper the build used rather than a second spelling of it.
#[test]
fn a_stable_release_requires_the_bundle_among_its_assets() {
    publish().has_all(&["scripts/flatpak_bundle.py name", "\"$flatpak_bundle\""]);
}
