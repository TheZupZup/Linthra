//! Holds the two halves of the optical-TOC channel (#631) to the same strings.
//!
//! A rename on either side is *silent*: the runner keeps answering on a name
//! nothing calls, Dart keeps calling a name nothing answers, and every disc
//! reports "this build cannot read discs". Nobody notices until somebody puts
//! a CD in. `scripts/check_linux_runner.py` does the same for Linthra's other
//! two Linux channels.

use linthra_guardrails::{file, regex, Text};

fn runner() -> Text {
    file("linux/runner/optical_toc_channel.cc")
}

/// The value of a string constant of the Dart half.
#[track_caller]
fn dart(constant: &str) -> String {
    file("lib/core/services/optical/method_channel_cdrom_toc_source.dart")
        .value(&regex(&format!(
            r"static const String {constant} =\s+'([^']+)';"
        )))
        .to_owned()
}

#[test]
fn the_channel_name_agrees() {
    runner().has(&format!("kChannelName =\n    \"{}\";", dart("channelName")));
}

#[test]
fn every_method_argument_reply_key_and_error_code_agrees() {
    for (native, constant) in [
        ("kReadTocMethod", "readTocMethod"),
        ("kDeviceArgument", "deviceArgument"),
        ("kFirstTrackKey", "firstTrackKey"),
        ("kLastTrackKey", "lastTrackKey"),
        ("kLeadOutKey", "leadOutKey"),
        ("kTracksKey", "tracksKey"),
        ("kTrackNumberKey", "trackNumberKey"),
        ("kTrackLbaKey", "trackLbaKey"),
        ("kTrackControlKey", "trackControlKey"),
        ("kCdTextKey", "cdTextKey"),
        ("kNoDiscError", "noDiscError"),
        ("kDiscChangedError", "discChangedError"),
        ("kUnreadableError", "unreadableError"),
        ("kDriveUnavailableError", "driveUnavailableError"),
        ("kPermissionDeniedError", "permissionDeniedError"),
    ] {
        runner().has(&format!("{native} = \"{}\"", dart(constant)));
    }
}

#[test]
fn it_is_compiled_in_registered_and_torn_down_again() {
    file("linux/runner/CMakeLists.txt").has("\"optical_toc_channel.cc\"");
    file("linux/runner/my_application.cc")
        .has_all(&["optical_toc_channel_new(", "optical_toc_channel_free"]);
}

/// The channel exists to read a table of contents. Nothing about that needs to
/// move a tray, lock a drive, start playback or open anything for writing.
#[test]
fn it_issues_no_write_eject_lock_or_play_ioctl() {
    runner().lacks_all(&[
        "CDROMEJECT",
        "CDROMCLOSETRAY",
        "CDROM_LOCKDOOR",
        "CDROMPLAYMSF",
        "CDROMPLAYTRKIND",
        "CDROMSTART",
        "CDROMSTOP",
        "CDROM_SEND_PACKET",
        "O_RDWR",
        "O_WRONLY",
    ]);
}

/// O_NONBLOCK is not an optimisation: without it, opening a CD-ROM blocks
/// until a disc is present and can make the kernel close the tray.
#[test]
fn it_opens_the_device_read_only_and_non_blocking() {
    runner().has("O_RDONLY | O_NONBLOCK | O_CLOEXEC");
}

#[test]
fn it_reads_the_table_of_contents_through_the_kernels_own_ioctls() {
    runner().has_all(&["CDROMREADTOCHDR", "CDROMREADTOCENTRY", "CDROM_LEADOUT"]);
}

// What it is careful about reporting. A review found these in the first cut,
// and no test can reach them without a drive, so the shape of each fix is held
// here instead of nowhere.

/// `CDS_NO_INFO` is what a drive with no status query answers, and
/// `CDS_DRIVE_NOT_READY` is one spinning up or fighting a damaged disc.
/// Collapsing either into "no disc" would hide a disc the user is holding the
/// case of.
#[test]
fn only_a_definite_empty_tray_is_reported_as_no_disc() {
    runner()
        .has_all(&["CDS_NO_DISC", "CDS_TRAY_OPEN"])
        .lacks("return status == CDS_DISC_OK;");
}

/// Otherwise the zero tail of the buffer reaches Dart as fabricated CD-Text
/// packs.
#[test]
fn a_short_sg_io_transfer_is_cut_back_to_what_arrived() {
    runner().has_all(&["io.resid", "buffer.resize("]);
}

/// Two discs can share a track range and a lead-out; only the full table
/// proves the disc in the drive is still the one that was read.
#[test]
fn the_disc_change_check_compares_the_whole_table_of_contents() {
    runner().has_all(&[
        "bool SameDisc(",
        "a.tracks[i].lba != b.tracks[i].lba",
        "a.tracks[i].control != b.tracks[i].control",
    ]);
}

/// The helpers fail two ways, an ioctl the kernel refused and an answer that
/// makes no sense, and only the first leaves anything in `errno`. Reading it
/// either way classified a malformed disc by whatever unrelated call failed
/// last on that worker thread. So each carries its own error.
#[test]
fn a_malformed_answer_is_never_classified_by_a_stale_errno() {
    runner().has_all(&[
        "const char* ReadTocHeader(",
        "const char* ReadTocEntry(",
        "const char* ReadWholeToc(",
        "if (const char* error = ReadWholeToc(fd, &toc, &saw_media))",
        "if (first < 1 || last < first || last > 99) return kUnreadableError;",
    ]);
}

/// The drive said it held a disc moments earlier, so ENOMEDIUM now means
/// somebody pressed eject. A drive answering CDS_NO_INFO has vouched for
/// nothing, so there it is an ordinary empty tray.
#[test]
fn a_disc_that_leaves_mid_read_is_a_change_and_an_empty_tray_is_not() {
    runner().has_all(&[
        "strcmp(error, kNoDiscError) == 0 ? kDiscChangedError",
        "bool saw_media = false;",
        "*confirmed = status == CDS_DISC_OK;",
        "saw_media && strcmp(error, kNoDiscError) == 0",
    ]);
}

/// A USB drive unplugged mid-read is drive_unavailable, and a marginal disc
/// that fails the second pass is unreadable. "The disc changed" would send the
/// caller back to retry a drive that is gone.
#[test]
fn the_verification_reports_its_own_failure_not_a_disc_change() {
    runner().has_all(&[
        "const char* verify_error = DriveStatusError(",
        "strcmp(verify_error, kNoDiscError) == 0",
    ]);
}

/// A Dart deadline cannot abort an ioctl, so without this each retry would
/// strand another worker thread and descriptor.
#[test]
fn a_drive_can_only_have_one_read_in_flight() {
    runner().has_all(&["class DeviceClaim", "ReadsInFlight()", "if (!claim.held())"]);
}
