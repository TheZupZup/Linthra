//! Checks on what isn't the app's code: the scripts, the workflows, the
//! packaging, the store metadata and the docs that go with them. Each file
//! holds one subject. They read the repository and run its scripts on
//! throwaway folders; none of them touches the network or changes a file here.

mod android_17_target;
mod android_automotive;
mod android_media_store_contract;
mod android_music_permission_manifest;
mod android_toolchain_update_guardrails;
mod dependency_update_guardrails;
mod fdroid_release_guardrails;
mod flathub_metadata_guardrails;
mod flathub_update_process;
mod flatpak_audio_smoke;
mod flatpak_ci_guardrails;
mod flatpak_launch_smoke;
mod flatpak_local_library_smoke;
mod flatpak_offline_build;
mod flutter_sdk_update_guardrails;
mod github_sponsor_distribution_guardrails;
mod google_play_publishing_guardrails;
mod just_audio_android_seek;
mod license_metadata_guardrails;
mod linux_release_ref;
mod media3_flac_fallback_build;
mod optical_toc_channel_contract;
mod prepare_release_bump;
mod release_metadata;
mod release_preflight;
mod toolchain_pins;
mod tooling_tests_in_ci;
mod vendored_tls_verifier;
