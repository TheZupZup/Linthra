use linthra_guardrails::{file, Text};

fn workflow() -> Text {
    file(".github/workflows/google-play-closed-testing.yml")
}

fn documentation() -> Text {
    file("docs/distribution/google-play/publishing.md")
}

// What starts it.

#[test]
fn it_reuses_the_android_release_build_instead_of_rebuilding_linthra() {
    workflow()
        .has_all(&[
            "workflow_run:",
            "Android Release Build",
            "linthra-release-signed-aab",
        ])
        .lacks("flutter build");
}

#[test]
fn it_only_considers_successful_upstream_runs() {
    workflow().has("github.event.workflow_run.conclusion == 'success'");
}

/// The stable-release workflow starts the signed Android build with
/// `gh workflow run`, so its upstream run reports `workflow_dispatch`.
/// Accepting only `push` would skip every stable release.
#[test]
fn it_accepts_both_pushed_tags_and_dispatched_release_builds() {
    workflow().has_all(&[
        "github.event.workflow_run.event == 'push'",
        "github.event.workflow_run.event == 'workflow_dispatch'",
    ]);
}

#[test]
fn it_publishes_tagged_releases_only_never_ad_hoc_manual_builds() {
    workflow().has_all(&[
        "linthra-v*-release-signed.aab)",
        "publish=false",
        "publish=true",
        "steps.bundle.outputs.publish == 'true'",
    ]);
}

/// A manual dispatch can pass a `release_tag` that matches pubspec.yaml but
/// was never tagged, which still gives a tag-shaped bundle name. The name
/// alone is no proof that a release exists.
#[test]
fn it_confirms_the_tag_named_by_the_bundle_exists() {
    workflow()
        .has("gh api \"repos/${GITHUB_REPOSITORY}/git/ref/tags/")
        .has("Refusing to publish an untagged build.")
        // It would also accept a branch named like a version.
        .lacks("gh api \"repos/${GITHUB_REPOSITORY}/commits/");
}

/// The stable release workflow creates an annotated tag, whose ref points at
/// a tag object rather than the commit it names.
#[test]
fn it_dereferences_annotated_tags_before_comparing_commits() {
    workflow().has_all(&[
        "[ \"$tag_object_type\" = \"tag\" ]",
        "gh api \"repos/${GITHUB_REPOSITORY}/git/tags/",
    ]);
}

/// Android Release Build checks out its dispatch ref, never the tag, so a
/// build dispatched while the branch carried commits past the tag makes a
/// tag-named bundle whose code the tag does not name.
#[test]
fn it_binds_the_bundle_to_the_commit_the_tag_names() {
    workflow().has_all(&[
        "SOURCE_SHA: ${{ github.event.workflow_run.head_sha }}",
        "[ \"$tag_sha\" != \"$SOURCE_SHA\" ]",
        "Refusing to publish code the tag does not name.",
    ]);
}

#[test]
fn it_keeps_repository_permissions_read_only() {
    workflow()
        .has_all(&["actions: read", "contents: read"])
        .lacks_all(&["contents: write", "actions: write"]);
}

// Who it publishes as.

#[test]
fn it_pins_the_permanent_android_package_name() {
    workflow().has("GOOGLE_PLAY_PACKAGE_NAME: io.github.thezupzup.linthra");
}

#[test]
fn it_reads_credentials_only_from_the_expected_secret() {
    workflow().has("secrets.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON");
    documentation().has("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON");
}

#[test]
fn it_takes_the_testing_track_from_a_repository_variable() {
    workflow().has("vars.GOOGLE_PLAY_TRACK");
    documentation().has("GOOGLE_PLAY_TRACK");
}

// Where it may publish.

#[test]
fn it_never_accepts_production_as_an_automatic_target() {
    workflow().has_all(&[
        "[ \"$requested\" = \"production\" ]",
        "Automatic production publishing is intentionally disabled.",
    ]);
    documentation().has("Do **not** set it to `production`");
}

/// The pinned action's `tracks` input is plural, so "internal,production"
/// must not slip past an exact comparison.
#[test]
fn it_rejects_production_inside_a_multi_track_value() {
    workflow()
        .has_all(&[
            "IFS=',' read -ra requested_tracks",
            "for requested in \"${requested_tracks[@]}\"",
        ])
        .lacks("[ \"$GOOGLE_PLAY_TRACK\" = \"production\" ]");
}

/// `read` stops at the first newline, so a value carrying one could hide an
/// entry behind it. The value is stripped of whitespace before being split,
/// and the upload action receives that same normalized value.
#[test]
fn it_strips_whitespace_before_splitting_and_ships_what_it_checked() {
    workflow()
        .has_all(&[
            "tr -d '[:space:]'",
            "<<< \"$tracks\"",
            "tracks: ${{ steps.config.outputs.tracks }}",
        ])
        .lacks("tracks: ${{ env.GOOGLE_PLAY_TRACK }}");
}

#[test]
fn it_requires_the_release_signed_aab_artifact() {
    workflow()
        .has_all(&[
            "select(.name == \"linthra-release-signed-aab\"",
            "Expected exactly one linthra-release-signed-aab artifact",
        ])
        .lacks("linthra-debug-signed-aab");
}

#[test]
fn it_skips_cleanly_until_google_play_is_connected() {
    workflow().has("Google Play publishing is not connected yet");
    documentation().has("missing service-account secret → skip with a notice");
}

// The upload action.

#[test]
fn it_pins_the_reviewed_upload_action_commit() {
    workflow()
        .has("r0adkll/upload-google-play@e738b9dd8f2476ea806d921b64aacd24f34515a5")
        .lacks("r0adkll/upload-google-play@v1");
}

#[test]
fn it_uses_the_current_plural_release_and_track_inputs() {
    workflow()
        .has_all(&["releaseFiles:", "tracks:"])
        .lacks_all(&["\n          releaseFile:", "\n          track:"]);
}

#[test]
fn it_publishes_testing_releases_as_completed() {
    workflow().has("status: completed");
}
