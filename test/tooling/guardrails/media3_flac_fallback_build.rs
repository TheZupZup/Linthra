//! Guards the Android build pieces that keep #674 fixed: the vendored Media3
//! FLAC decoder, the libFLAC it builds from, and the patched just_audio player
//! that uses it only when the platform cannot decode FLAC.
//!
//! None of these fail loudly when they drift. A mismatched Media3 version, a
//! dropped ABI, an extension mode that puts libFLAC first, or a shrunk-away
//! renderer all still build, and bring back silent playback or an extra CPU
//! cost on every device.

use std::collections::BTreeSet;
use std::fs;

use linthra_guardrails::{file, regex, repo_path, Text};

const MODULE: &str = "third_party/media3_decoder_flac";

fn module(relative: &str) -> Text {
    file(&format!("{MODULE}/{relative}"))
}

fn player() -> Text {
    file(
        "third_party/just_audio/android/src/main/java/com/ryanheise/just_audio/\
         AudioPlayer.java",
    )
}

fn cmake() -> Text {
    module("src/main/jni/CMakeLists.txt")
}

fn names_in(folder: &str) -> BTreeSet<String> {
    fs::read_dir(repo_path(folder))
        .expect(folder)
        .map(|entry| entry.expect(folder).file_name())
        .map(|name| name.into_string().expect("a UTF-8 name"))
        .collect()
}

/// Media3 does not support a decoder module from another release.
#[test]
fn the_module_is_built_against_the_media3_version_just_audio_uses() {
    let just_audio = file("third_party/just_audio/android/build.gradle");
    let used = just_audio.value(&regex(r#"def exoplayer_version = "([^"]+)""#));
    let gradle = module("build.gradle");
    let built_against = gradle.value(&regex(r"androidx\.media3:media3-exoplayer:([^']+)'"));
    assert_eq!(built_against, used);
    module("PATCHES.md").has(&format!("| Version | {used},"));
}

#[test]
fn the_module_is_part_of_the_android_build_and_packaged_by_the_app() {
    file("android/settings.gradle").has_all(&[
        "include \":media3_decoder_flac\"",
        "project(\":media3_decoder_flac\").projectDir = \
         file(\"../third_party/media3_decoder_flac\")",
    ]);
    file("android/app/build.gradle").has("implementation project(\":media3_decoder_flac\")");
}

#[test]
fn every_abi_linthra_ships_gets_the_native_decoder() {
    module("build.gradle").has("abiFilters 'armeabi-v7a', 'arm64-v8a', 'x86_64'");
    // The per-ABI release builds are exactly these three.
    file(".github/workflows/android-release-build.yml").has(
        "for entry in \"armeabi-v7a:android-arm\" \"arm64-v8a:android-arm64\" \
         \"x86_64:android-x64\"",
    );
}

#[test]
fn sdk_levels_and_ndk_follow_the_app_never_a_second_pin() {
    module("build.gradle")
        .has_all(&[
            "def appAndroid = project(':app').android",
            "compileSdk appAndroid.compileSdk",
            "ndkVersion appAndroid.ndkVersion",
            "minSdk appAndroid.defaultConfig.minSdk",
        ])
        .never_matches(&regex(r"minSdk\s+\d"));
}

/// Media3's extension FlacExtractor would decode in the extractor on every
/// device, bypassing platform decoders. It must stay out of the build.
#[test]
fn the_platform_decoder_stays_first_and_libflac_is_only_a_fallback() {
    player()
        .has_all(&[
            "EXTENSION_RENDERER_MODE_ON",
            "new ExoPlayer.Builder(context, buildRenderersFactory())",
        ])
        .lacks("EXTENSION_RENDERER_MODE_PREFER");

    let classes = names_in(&format!(
        "{MODULE}/src/main/java/androidx/media3/decoder/flac"
    ));
    assert!(classes.contains("LibflacAudioRenderer.java"));
    assert!(!classes.contains("FlacExtractor.java"));
}

#[test]
fn undecodable_audio_is_reported_with_the_code_linthra_classifies() {
    player().has_all(&[
        "tracks.containsType(C.TRACK_TYPE_AUDIO)",
        "tracks.isTypeSelected(C.TRACK_TYPE_AUDIO)",
        "PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED",
        "player.stop();",
    ]);
    // The value Media3 gives ERROR_CODE_DECODING_FORMAT_UNSUPPORTED.
    file("lib/core/services/stream_interruption.dart")
        .has("const int unsupportedAudioFormatErrorCode = 4005;");
}

#[test]
fn r8_cannot_shrink_the_reflectively_loaded_renderer_away() {
    module("build.gradle")
        .has("consumerProguardFiles 'proguard-rules.txt', 'linthra-consumer-rules.pro'");
    module("linthra-consumer-rules.pro").has_all(&[
        "-keep class androidx.media3.decoder.flac.LibflacAudioRenderer",
        "-keep class androidx.media3.decoder.flac.FlacLibrary",
    ]);
}

// The native build.

#[test]
fn it_compiles_exactly_the_vendored_libflac_decoder_sources() {
    let cmake = cmake();
    let listed: BTreeSet<String> = cmake
        .values(&regex(r"\$\{LIBFLAC_ROOT\}/src/libFLAC/([a-z0-9_]+\.c)"))
        .into_iter()
        .map(str::to_owned)
        .collect();
    let mut vendored = names_in("third_party/libflac/src/libFLAC");
    vendored.retain(|name| name.ends_with(".c"));
    assert_eq!(listed, vendored);

    // Decoder only: no encoder or metadata-editing code is built.
    for source in &listed {
        assert!(!source.contains("encoder"), "{source}");
        assert!(!source.contains("metadata_"), "{source}");
    }
}

#[test]
fn it_keeps_its_hardening_flags() {
    cmake().has_all(&[
        "-fwrapv",
        "-fstack-protector-strong",
        "-fvisibility=hidden",
        "-ffile-prefix-map=",
        "-Wl,-z,relro",
        "-Wl,-z,now",
        "-Wl,--no-undefined",
        "-Wl,--exclude-libs,ALL",
        "-Wl,-z,max-page-size=16384",
        "-Wl,--build-id=none",
        "FLAC__NO_ASM",
        "FLAC__HAS_OGG=0",
    ]);
}

/// lld hashes the unstripped library into the GNU build ID, and its debug info
/// records the NDK's install path and AGP's build folder. AGP strips the debug
/// info but not the ID, so F-Droid's rebuild got a different one than the
/// published APK from the same code (#703).
#[test]
fn it_links_without_a_gnu_build_id() {
    let cmake = cmake();
    let code = Text::new(cmake.name(), regex("#.*").replace_all(&cmake, ""));
    let options = code.value(&regex(
        r"target_link_options\(\s*flacJNI\s+PRIVATE([^)]*)\)",
    ));
    assert!(options
        .split_whitespace()
        .any(|option| option == "-Wl,--build-id=none"));

    // Scoped to this target: the NDK's own --build-id=sha1 comes first on the
    // link line and this overrides it. Nothing global, and no second setting
    // anywhere that could win instead.
    code.lacks("add_link_options")
        .never_matches(&regex(r"CMAKE_\w*LINKER_FLAGS"))
        .has_times("--build-id", 1);
}

#[test]
fn the_built_library_is_checked_on_every_pr_for_every_abi() {
    file(".github/workflows/android-debug-apk.yml")
        .has_in_order(&[
            "run: flutter build apk --debug",
            "run: scripts/check_flac_jni_elf.sh build/app/outputs/flutter-apk/app-debug.apk",
        ])
        .has("pull_request:");

    file("scripts/check_flac_jni_elf.sh").has_all(&[
        // Its default ABIs are exactly the module's abiFilters.
        "abis=(armeabi-v7a arm64-v8a x86_64)",
        "NT_GNU_BUILD_ID",
        "GNU_RELRO",
        "BIND_NOW",
        "16384",
        "GNU_STACK",
        "Java_",
        "__stack_chk_fail",
    ]);
}

#[test]
fn libflac_is_pinned_to_a_reviewed_release_commit() {
    file("third_party/libflac/PATCHES.md").has_all(&[
        "| Version | 1.5.0",
        "`1507800de4b70e21be71f38caa0d9079d0bc6e45`",
    ]);
    cmake().has("PACKAGE_VERSION=\"1.5.0\"");
}
