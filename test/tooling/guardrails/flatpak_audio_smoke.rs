//! Guardrails for the Flatpak audio playback smoke (#446).
//!
//! The smoke itself only runs on a runner with flatpak-builder, which is a
//! 90-minute job. These read the harness, the lifecycle tool and the workflow
//! as text, so what makes that job *mean* something (the libmpv identity check,
//! the negative controls, the absence of credentials) can't be dropped in a PR
//! that never triggers the heavy build.

use linthra_guardrails::{file, Text};

fn harness() -> Text {
    file("scripts/flatpak_audio_smoke.sh")
}

/// The smoke that plays audio inside the sandbox.
fn lifecycle() -> Text {
    file("tool/linux_audio_backend_smoke.dart")
}

fn workflow() -> Text {
    file(".github/workflows/flatpak-build.yml")
}

// The lifecycle tool.

#[test]
fn it_walks_every_transport_step_the_issue_asks_for() {
    lifecycle().has_all(&[
        "controller.playTrack(",
        "controller.play()",
        "controller.pause()",
        "controller.seek(",
        "controller.stop()",
        "controller.dispose()",
    ]);
}

/// A status flag flipping is not playback, and "paused" that keeps counting is
/// not a pause. Both assertions are about the clock, not the label.
#[test]
fn it_asserts_the_position_moves_and_then_stops_moving() {
    lifecycle().has_all(&[
        "state.position > Duration.zero",
        "the position never advanced past zero",
        "while paused",
        "_pauseDriftAllowance",
    ]);
}

/// Measured from where the seek landed, not from the target: the tolerance
/// accepts a position slightly past the target, so comparing with the target
/// would be true before playback resumed.
#[test]
fn it_proves_a_seek_moved_the_decoder_not_just_the_reported_position() {
    lifecycle().has_all(&[
        "final Duration landedAt",
        "state.position > landedAt",
        "state.status == PlaybackStatus.playing &&",
        "where the seek ",
    ]);
}

/// libmpv only logs a file it can't open and goes idle, which used to leave
/// the load waiting forever. The smoke proves that ends in an error with a
/// reason, and polls rather than awaiting the load, so a regression fails it
/// instead of hanging it.
#[test]
fn it_proves_a_file_libmpv_cannot_play_fails_instead_of_loading_forever() {
    lifecycle().has_all(&[
        "await _exerciseUnplayableFile(",
        "unawaited(controller.playTrack(",
        "state.status != PlaybackStatus.error",
        "controller.state.failure == null",
    ]);
}

/// The whole point of running inside the sandbox: if a host libmpv can answer
/// for the packaged one, a package that ships none still passes.
#[test]
fn it_reads_back_which_libmpv_the_loader_opened() {
    lifecycle().has_all(&[
        "/proc/self/maps",
        "LINTHRA_AUDIO_SMOKE_REQUIRE_LIBMPV_PREFIX",
        "no libmpv is mapped into this process",
    ]);
}

#[test]
fn it_needs_no_credential_and_no_network() {
    lifecycle()
        .has("Directory.systemTemp.createTemp")
        .lacks_all(&["http://", "https://"]);
}

#[test]
fn it_sanitizes_failure_output_before_printing_it() {
    lifecycle().has_all(&[
        "sanitizer.clean(error.toString())",
        "sanitizer.clean(stackTrace.toString())",
        "'/home/<user>'",
        "'/run/user/<uid>'",
    ]);
}

// The sandbox harness.

#[test]
fn the_harness_installs_only_from_the_repository_built_in_the_same_run() {
    harness()
        .has_all(&[
            "REMOTE_NAME=\"linthra-audio-smoke-$$\"",
            "--no-gpg-verify",
            "flatpak --user install -y \"$REMOTE_NAME\"",
        ])
        .lacks_all(&["https://", "curl ", "wget "]);
}

#[test]
fn the_harness_never_touches_an_installation_it_did_not_make() {
    harness().has_all(&[
        "flatpak --user info \"$APP_ID\"",
        "flatpak --system info \"$APP_ID\"",
        "$APP_ID is already installed",
        "trap cleanup EXIT",
        "flatpak --user uninstall -y \"$APP_ID\"",
    ]);
}

/// An installed build and an app-data tree are two different questions (#629).
/// An ordinary uninstall leaves ~/.var/app/<app id>/ in place, so a contributor
/// who removed an older build still has their library, settings, offline audio
/// and credentials there while nothing is installed. `--delete-data` took that,
/// and the app's permission-store entries, where the document-portal grants for
/// their music folders live.
#[test]
fn the_harness_deletes_app_data_only_when_this_run_created_it() {
    let harness = harness();
    harness
        .without_comments()
        .because("a guard about the data tree cannot also clear the permission store")
        .lacks("--delete-data");
    harness
        .has_all(&[
            "APP_DATA_DIR=\"$HOME/.var/app/$APP_ID\"",
            "[[ -e \"$APP_DATA_DIR\" ]] && APP_DATA_EXISTED=1",
            "(( ! APP_DATA_EXISTED ))",
            "rm -rf -- \"$APP_DATA_DIR\"",
        ])
        .because("after the install the answer is always yes")
        .has_in_order(&["APP_DATA_EXISTED=1", "flatpak --user install"]);
}

/// The shadow library used to go with the whole tree. When the tree is somebody
/// else's and stays, the one directory this run put inside it goes by name.
#[test]
fn the_harness_removes_its_shadow_directory_even_when_the_data_tree_stays() {
    harness()
        .has_all(&[
            "SHADOW_HOST_DIR=\"$APP_DATA_DIR/cache/$SHADOW_DIR_NAME\"",
            // One name, passed into the sandbox rather than written twice.
            "sh \"$SMOKE_COMMAND\" \"$SHADOW_DIR_NAME\"",
            // The sandbox's own cache directory, which Flatpak maps to the
            // `cache/` the cleanup reads.
            "shadow=\"$XDG_CACHE_HOME/$2\"",
            "rm -rf -- \"$SHADOW_HOST_DIR\"",
        ])
        .because("a control that died halfway still left a directory behind")
        .has_in_order(&["SHADOW_CREATED=1", "expect_failure \"a libmpv that carries"]);
}

#[test]
fn the_harness_requires_the_packaged_libmpv() {
    harness().has_all(&[
        "--env=LINTHRA_AUDIO_SMOKE_REQUIRE_LIBMPV_PREFIX=/app/",
        "grep -q 'libmpv in use: /app/'",
    ]);
}

/// A smoke that cannot fail proves nothing. Both ways this one is supposed to
/// catch a broken package are exercised, and a control that passes fails the
/// job. One that could not be set up is not one that passed.
#[test]
fn negative_controls_run_and_a_passing_one_fails_the_job() {
    harness().has_all(&[
        "expect_failure()",
        "fail \"the smoke passed $what, so it cannot detect a broken package\"",
        "could not set up the negative control",
        "never mentioned",
    ]);
}

/// The first attempt used a zero-byte file under one name, and CI proved both
/// halves wrong: an unreadable ELF header is skipped rather than loaded, and
/// media_kit tries "libmpv.so" before "libmpv.so.2", so the real library was
/// opened before the shadow was looked at.
#[test]
fn the_shadow_covers_every_name_media_kit_tries_with_a_library_that_loads() {
    harness()
        .has_all(&[
            "for soname in libmpv.so libmpv.so.2 libmpv.so.1",
            "cp -L \"$donor\" \"$shadow/$soname\"",
            "LD_LIBRARY_PATH=\"$shadow",
        ])
        .lacks(": >\"$shadow/libmpv.so");
}

/// The packaged app hangs on a library that loads under libmpv's name but
/// exports none of its symbols, so what this control proves is that such a
/// library cannot give a *passing* smoke. The other one still has to fail
/// promptly and say why, and `bounded` is never a licence to hang.
#[test]
fn the_shadow_control_is_bounded_and_the_identity_control_is_named() {
    harness().has_all(&[
        "expect_failure \"a libmpv that carries none of mpv's symbols\" 'libmpv' bounded",
        "expect_failure \"a libmpv loaded outside the required prefix\" 'libmpv' named",
        "fail \"the smoke hung $what and was killed after",
    ]);
}

#[test]
fn the_libmpv_identity_check_itself_is_proven_to_fire() {
    harness().has("--env=LINTHRA_AUDIO_SMOKE_REQUIRE_LIBMPV_PREFIX=/nowhere-a-package-installs/");
}

/// GitHub does not serve a job's log until it ends, so an unbounded run costs
/// the full job timeout and leaves nothing to read.
#[test]
fn every_sandbox_run_is_bounded_and_hitting_the_bound_is_a_failure() {
    harness()
        .has_all(&[
            "bounded_run()",
            "RUN_TIMEOUT_SECONDS",
            "timeout --signal=TERM --kill-after=30",
            "hung inside the sandbox and was killed",
            // The install probe is a `flatpak run` too, and sandbox startup is
            // exactly where a stall would go unnoticed.
            "bounded_run flatpak run --command=sh",
            "fail \"checking for $SMOKE_COMMAND hung",
        ])
        .because("the positive run must go through bounded_run too")
        .lacks(
            "  xvfb-run --auto-servernum --server-args='-screen 0 1280x720x24' \\\n  \
             dbus-run-session -- \\\n  flatpak run \\\n  --env=LINTHRA_AUDIO_SMOKE_AO",
        );
}

#[test]
fn the_harness_sanitizes_everything_it_prints() {
    harness().has_all(&[
        "sanitize()",
        "/run/user/<uid>",
        "/home/<user>",
        "sanitize <\"$LOG_FILE\"",
    ]);
}

// The workflow.

/// A change to the Linux playback stack can break only inside the sandbox, so
/// the smoke's own imports have to be able to trigger it.
#[test]
fn the_workflow_runs_when_the_audio_implementation_changes() {
    workflow().has_all(&[
        "- 'lib/core/services/linux_playback_controller.dart'",
        "- 'lib/core/services/just_audio_playback_controller.dart'",
    ]);
}

#[test]
fn the_workflow_runs_the_smoke_against_the_derived_manifest() {
    workflow().has_all(&[
        "python3 scripts/make_flatpak_smoke_manifest.py",
        "io.github.thezupzup.linthra.sandbox-smoke.yml",
        "bash ../scripts/flatpak_audio_smoke.sh repo-sandbox-smoke",
    ]);
}

/// The submission build stays a separate job on the untouched manifest, so the
/// package Flathub would get is still built and launched on every run.
#[test]
fn the_submission_manifest_keeps_building_on_its_own() {
    workflow().has_all(&[
        "--repo=repo-ci",
        "bash ../scripts/flatpak_launch_smoke.sh repo-ci",
    ]);
}

/// The release job after a tag signs the bundle; this one sees no secret.
#[test]
fn the_smoke_job_stays_read_only_and_secret_free() {
    let workflow = workflow();
    workflow.has("permissions:\n  contents: read");
    workflow.job("sandbox-smokes").lacks("secrets.");
}
