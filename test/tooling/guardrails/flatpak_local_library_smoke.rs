//! Guardrails for the Flatpak local-library sandbox smoke (#447).
//!
//! The smoke needs a 90-minute flatpak-builder run, so what makes it mean
//! anything is held here as text: that the grant stays narrow, that the
//! isolation probes are real, that losing access is recoverable rather than
//! destructive, and that none of it leaks a music path.

use linthra_guardrails::{file, Text};

fn harness() -> Text {
    file("scripts/flatpak_local_library_smoke.sh")
}

/// The harness without its comments: they explain at length which grants it
/// deliberately does *not* use.
fn harness_commands() -> Text {
    harness().without_comments()
}

fn smoke() -> Text {
    file("tool/linux_local_library_smoke.dart")
}

// The package stays free of filesystem permissions. The entire point of #447 is
// proving the narrow path works, so nothing may quietly widen the package while
// making the smoke pass.

#[test]
fn the_submission_manifest_grants_no_filesystem_access() {
    file("flatpak/io.github.thezupzup.linthra.yml").lacks_all(&["--filesystem=", "--persist="]);
}

#[test]
fn the_harness_grants_one_folder_per_run_and_never_an_override() {
    harness().has("grant_args=(\"--filesystem=$MUSIC_DIR\")");
    harness_commands()
        .because("an override would test the override, not the package")
        .lacks_all(&[
            "flatpak override --filesystem",
            "--filesystem=home",
            "--filesystem=host",
        ]);
}

/// A machine that already has a filesystem override would report a pass that
/// belongs to the override.
#[test]
fn the_harness_refuses_to_run_under_an_existing_override() {
    harness().has_all(&[
        "flatpak override $scope $target --show",
        "already grants filesystem access",
    ]);
}

// The granted folder is really exercised.

#[test]
fn the_scan_is_the_production_wiring_not_a_stub() {
    smoke().has_all(&[
        "LocalLibraryScanner(",
        "LocalMusicSource(",
        "const PlatformAudioFileScanner()",
        "FilesystemLocalMetadataReader()",
    ]);
}

#[test]
fn metadata_is_asserted_against_the_tags_the_fixture_wrote() {
    smoke().has_all(&[
        "_expect(wav.title, _wavTitle, 'the WAV title')",
        "_expect(wav.artistName, _artist,",
        "_expect(wav.albumName, _album,",
        "_expect(wav.trackNumber, 1,",
    ]);
}

#[test]
fn artwork_is_decoded_and_never_written_into_the_music_folder() {
    smoke().has_all(&[
        "_decodedSize(cover)",
        "cover.path.startsWith(config.root)",
        "the cover was cached inside the user\\'s music folder",
    ]);
}

#[test]
fn playback_is_asserted_on_the_clock_not_on_a_status_flag() {
    smoke().has_all(&["state.position > Duration.zero", "never started playing"]);
}

#[test]
fn a_non_audio_file_has_to_be_skipped_not_merely_absent() {
    smoke().has_all(&["_textRelativePath", "scan.report.skippedUnsupported < 1"]);
}

// Isolation.

#[test]
fn the_smoke_refuses_to_pass_without_a_host_probe() {
    smoke().has("no host probe was configured");
}

#[test]
fn both_probes_sit_beside_the_music_folder_in_the_host_home() {
    harness().has_all(&[
        "mktemp -d \"$HOME/linthra-local-library-smoke",
        "mktemp -d \"$HOME/linthra-local-library-sibling",
        "mktemp \"$HOME/.linthra-local-library-sentinel",
    ]);
}

/// "Invisible" would prove nothing if the smoke had deleted them.
#[test]
fn the_probes_are_checked_again_on_the_host_afterwards() {
    harness().has_all(&[
        "[[ -r \"$SENTINEL_FILE\" ]]",
        "the isolation result would be meaningless",
    ]);
}

// Losing access is recoverable, not destructive.

#[test]
fn the_revoked_run_gets_no_grant_at_all() {
    harness().has("run_mode revoked revoked");
}

#[test]
fn the_failure_is_classified_explained_and_non_destructive() {
    smoke().has_all(&[
        "LocalScanError.folderUnavailable",
        "carries no message for the user",
        "retained.isWritable",
        "the previously indexed track was dropped rather than kept",
        "bare.retentionUnavailable",
    ]);
}

#[test]
fn the_library_is_scanned_again_after_a_restart() {
    harness().has_all(&["Re-scanning after a restart", "survived a restart"]);
}

// Hygiene.

#[test]
fn it_has_no_credentials_no_network_and_no_committed_media() {
    harness_commands().lacks_all(&["https://", "curl ", "wget "]);
    smoke().lacks_all(&["http://", "https://"]);
}

#[test]
fn music_paths_are_sanitized_out_of_failure_output() {
    harness().has("sanitize()");
    smoke().has_all(&[
        "'<music-folder>'",
        "'/home/<user>'",
        "sanitizer.clean(error.toString())",
    ]);
}

/// A hung job serves no log until it ends, so an unbounded run costs the whole
/// job timeout and reports nothing.
#[test]
fn every_sandbox_run_is_bounded_and_fails_when_it_hits_the_bound() {
    harness().has_all(&[
        "RUN_TIMEOUT_SECONDS",
        "timeout --signal=TERM --kill-after=30",
        "fail \"the $mode run hung and was killed after",
        // The install probe is a `flatpak run` too, and sandbox startup is
        // exactly where a stall would go unnoticed.
        "fail \"checking for $SMOKE_COMMAND hung",
    ]);
}

#[test]
fn the_harness_leaves_nothing_of_its_own_behind() {
    harness().has_all(&[
        "trap cleanup EXIT",
        "rm -rf -- \"$MUSIC_DIR\"",
        "rm -rf -- \"$SIBLING_DIR\"",
        "flatpak --user uninstall -y \"$APP_ID\"",
        "rm -rf -- \"$APP_DATA_DIR\"",
    ]);
}

/// ...and nothing of anyone else's (#629): the app-data tree survives an
/// ordinary uninstall, and `--delete-data` would take it, with the
/// document-portal grants for the music folders this smoke exists to prove
/// work.
#[test]
fn app_data_is_deleted_only_when_this_run_created_it() {
    harness_commands()
        .because("a guard about the data tree cannot also clear the permission store")
        .lacks("--delete-data");
    harness()
        .has_all(&[
            "APP_DATA_DIR=\"$HOME/.var/app/$APP_ID\"",
            "[[ -e \"$APP_DATA_DIR\" ]] && APP_DATA_EXISTED=1",
            "(( ! APP_DATA_EXISTED ))",
        ])
        .because("after the install the answer is always yes")
        .has_in_order(&["APP_DATA_EXISTED=1", "flatpak --user install"]);
}

#[test]
fn ci_runs_it_against_the_packaged_app() {
    file(".github/workflows/flatpak-build.yml")
        .has("bash ../scripts/flatpak_local_library_smoke.sh repo-sandbox-smoke");
}
