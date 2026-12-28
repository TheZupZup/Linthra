//! The Kotlin half of rustls-platform-verifier is built from source in the
//! Android app (android/app/src/main/kotlin/org/rustls/platformverifier/), so
//! it has to be the release the Rust half is: the crate calls into it by name
//! over JNI, and a mismatch breaks TLS on Android with no compile error.

use linthra_guardrails::{file, lines};

#[test]
fn the_vendored_android_verifier_is_the_release_cargo_pins() {
    let manifest = file("native/linthra_core/Cargo.toml");
    let version = manifest.value(&lines(r#"^rustls-platform-verifier = "=([0-9.]+)"$"#));

    file("native/linthra_core/Cargo.lock").has(&format!(
        "name = \"rustls-platform-verifier\"\nversion = \"{version}\""
    ));
    file("android/app/src/main/kotlin/org/rustls/platformverifier/CertificateVerifier.kt").has(
        &format!("Vendored, unmodified, from rustls-platform-verifier v/{version}"),
    );
}

/// Only Rust reaches it, over JNI, so R8 sees dead code and strips it unless
/// told otherwise; HTTPS then fails in every release build.
#[test]
fn r8_keeps_it_in_release_builds() {
    file("android/app/proguard-rules.pro")
        .has("-keep, includedescriptorclasses class org.rustls.platformverifier.** { *; }");
}

#[test]
fn the_app_initializes_it_in_every_process() {
    file("android/app/src/main/AndroidManifest.xml").has("android:name=\".LinthraApplication\"");
    file("android/app/src/main/kotlin/io/github/thezupzup/linthra/LinthraApplication.kt")
        .has("NativeTls.initialize(this)");
}
