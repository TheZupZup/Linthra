//! The Linux sound system for Dart (`audio_backend`): which there are to
//! choose from, and what libmpv is told for one.

use flutter_rust_bridge::frb;

use crate::audio_backend::{self, Backend};

/// The sound system libmpv plays through.
#[derive(Clone, Copy)]
pub enum AudioBackend {
    Auto,
    PipeWire,
    PulseAudio,
    Alsa,
}

#[frb(sync)]
pub fn audio_backends_offered(flatpak: bool) -> Vec<AudioBackend> {
    audio_backend::offered(flatpak)
        .into_iter()
        .map(AudioBackend::of)
        .collect()
}

/// The name saved for a choice.
#[frb(sync)]
pub fn audio_backend_name(backend: AudioBackend) -> String {
    audio_backend::name(backend.core()).to_owned()
}

#[frb(sync)]
pub fn audio_backend_from_name(name: &str) -> AudioBackend {
    AudioBackend::of(audio_backend::from_name(name))
}

/// libmpv's `ao` for a choice and the device it plays to. Empty is its own
/// order.
#[frb(sync)]
pub fn audio_backend_drivers(backend: AudioBackend, device: &str) -> String {
    audio_backend::drivers(backend.core(), device)
}

#[frb(sync)]
pub fn audio_backend_reaches(backend: AudioBackend, device: &str) -> bool {
    audio_backend::reaches(backend.core(), device)
}

/// Whether libmpv plays through another sound system than the one chosen.
#[frb(sync)]
pub fn audio_backend_fell_back(backend: AudioBackend, in_use: &str) -> bool {
    audio_backend::fell_back(backend.core(), in_use)
}

impl AudioBackend {
    fn of(backend: Backend) -> Self {
        match backend {
            Backend::Auto => Self::Auto,
            Backend::PipeWire => Self::PipeWire,
            Backend::PulseAudio => Self::PulseAudio,
            Backend::Alsa => Self::Alsa,
        }
    }

    fn core(self) -> Backend {
        match self {
            Self::Auto => Backend::Auto,
            Self::PipeWire => Backend::PipeWire,
            Self::PulseAudio => Backend::PulseAudio,
            Self::Alsa => Backend::Alsa,
        }
    }
}
