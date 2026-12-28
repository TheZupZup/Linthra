use linthra_guardrails::{file, Text};

fn channel() -> Text {
    file(
        "android/app/src/main/kotlin/io/github/thezupzup/linthra/\
         AndroidMediaLibraryChannel.kt",
    )
}

#[test]
fn a_scan_fails_closed_when_no_cursor_is_returned() {
    channel().has("?: throw IllegalStateException(\"MediaStore query returned no cursor\")");
}

/// The split itself is covered by MediaStoreTrackTest on the JVM.
#[test]
fn track_numbers_decode_the_disc_encoded_thousands_field() {
    channel().has_all(&[
        "val rawTrack = cursor.getInt(trackIndex)",
        "MediaStoreTrack.track(rawTrack)",
        "MediaStoreTrack.disc(rawTrack)",
        "\"disc\" to disc",
    ]);
}

#[test]
fn rows_carry_a_stable_source_namespaced_album_id() {
    channel().has_all(&[
        "MediaStore.Audio.Media.ALBUM_ID",
        "\"android-mediastore:$albumId\"",
        "\"albumId\" to albumId",
    ]);
}

/// EXTERNAL_CONTENT_URI aggregates every external volume from Android 10 on,
/// and ALBUM_ID is only unique within one volume's database. Without the
/// volume in the key, an album on an SD card can collide with an unrelated
/// one on internal storage, and the two are grouped as one.
#[test]
fn album_ids_are_namespaced_by_storage_volume_where_android_exposes_it() {
    channel()
        .has_all(&[
            "MediaStore.Audio.Media.VOLUME_NAME",
            "\"android-mediastore:$volume:$albumId\"",
        ])
        .because("VOLUME_NAME does not exist below Android 10, and asking for it throws")
        .has("Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q");
}
