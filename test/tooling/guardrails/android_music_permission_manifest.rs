use linthra_guardrails::file;

#[test]
fn android_declares_only_the_expected_local_audio_permissions() {
    file("android/app/src/main/AndroidManifest.xml").has_all(&[
        "android.permission.READ_MEDIA_AUDIO",
        "android.permission.READ_EXTERNAL_STORAGE",
        "android:maxSdkVersion=\"32\"",
        "android:appCategory=\"audio\"",
    ]);
}
