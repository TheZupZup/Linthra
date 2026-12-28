//! Pins how the vendored Android player answers a seek that is in flight when
//! playback fails (change 4 in third_party/just_audio/PATCHES.md).
//!
//! Neither way this can break shows up off a device: the seek never returns
//! (upstream's behaviour), or it is rejected, and the failure the controller
//! already handles from the event stream comes back a second time as an
//! unhandled PlatformException from a seek nobody awaited.

use linthra_guardrails::{file, Text};

const SEND_ERROR: &str =
    "private void sendError(String errorCode, String errorMsg, Object details)";

fn player() -> Text {
    file(
        "third_party/just_audio/android/src/main/java/com/ryanheise/just_audio/\
         AudioPlayer.java",
    )
}

/// The body of the method declared by `signature`, braces included.
#[track_caller]
fn body(signature: &str) -> Text {
    let java = player();
    let declared = java.at(signature);
    let open = declared + java[declared..].find('{').expect("a body");
    let mut depth = 0;
    for (at, letter) in java[open..].char_indices() {
        match letter {
            '{' => depth += 1,
            '}' => depth -= 1,
            _ => continue,
        }
        if depth == 0 {
            return Text::new(signature, &java[open..=open + at]);
        }
    }
    panic!("unbalanced braces after {signature}");
}

#[test]
fn every_failure_goes_out_through_send_error() {
    player().has_times("eventChannel.error(", 1);
    body(SEND_ERROR).has("eventChannel.error(");
    body("public void onPlayerError(PlaybackException error)").has("sendError(");
}

#[test]
fn a_failure_releases_the_pending_seek_after_reporting_itself() {
    body(SEND_ERROR)
        .because("the controller must hear the failure before the seek returns")
        .has_in_order(&["eventChannel.error(", "abortSeek();"]);
}

#[test]
fn a_pending_seek_is_only_ever_answered_with_success() {
    player().lacks("seekResult.error(");
    body("private void abortSeek()").has("seekResult.success(");
}
