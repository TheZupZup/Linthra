//! The equalizer for Dart (`equalizer`): what is saved, what a preset is, and
//! what each player is asked for.

use flutter_rust_bridge::frb;

use crate::equalizer;

pub enum EqualizerPreset {
    Flat,
    BassBoost,
    TrebleBoost,
    Vocal,
    Custom,
}

/// What the listener chose. `custom` has one gain in dB per band.
pub struct EqualizerValues {
    pub enabled: bool,
    pub preset: EqualizerPreset,
    pub custom: Vec<f64>,
}

/// What a curve asks of the player.
pub struct EqualizerTuning {
    /// The gain of each band, in dB.
    pub gains: Vec<f64>,
    /// How far to turn the song down for it, as a volume of 0 to 1. Already
    /// in `mpv_filters`.
    pub headroom: f64,
    /// libmpv's `af`.
    pub mpv_filters: String,
}

/// The bands' frequencies in Hz.
#[frb(sync)]
pub fn equalizer_frequencies() -> Vec<f64> {
    equalizer::FREQUENCIES.to_vec()
}

/// The most a band goes up or down, in dB.
#[frb(sync)]
pub fn equalizer_max_gain() -> f64 {
    equalizer::MAX_GAIN_DB
}

/// Reads a saved record. None, a broken one or a panic is off and flat.
#[frb(sync)]
pub fn equalizer_read(stored: Option<String>) -> EqualizerValues {
    crate::ffi::fail_safe(
        || from_core(stored.map_or(equalizer::DEFAULTS, |stored| equalizer::read(&stored))),
        || from_core(equalizer::DEFAULTS),
    )
}

/// The record to save.
#[frb(sync)]
pub fn equalizer_write(values: EqualizerValues) -> String {
    let settings = to_core(values);
    crate::ffi::fail_safe(|| equalizer::write(&settings), String::new)
}

/// The gain of each band, whether the equalizer is on or not.
#[frb(sync)]
pub fn equalizer_gains(values: EqualizerValues) -> Vec<f64> {
    to_core(values).gains().to_vec()
}

/// What to ask the player for, or None to leave the sound as it is (also
/// after a panic).
#[frb(sync)]
pub fn equalizer_tuning(values: EqualizerValues) -> Option<EqualizerTuning> {
    crate::ffi::fail_safe(
        || {
            let gains = to_core(values).playing()?;
            Some(EqualizerTuning {
                gains: gains.to_vec(),
                headroom: equalizer::headroom_volume(&gains),
                mpv_filters: equalizer::mpv_filters(&gains),
            })
        },
        || None,
    )
}

/// libmpv's `af` for a player that had the equalizer and plays without: the
/// same filters, changing nothing.
#[frb(sync)]
pub fn equalizer_flat_mpv_filters() -> String {
    equalizer::mpv_filters(&equalizer::FLAT)
}

/// The level of each of an Android device's own bands, in hundredths of a dB.
/// Empty after a panic.
#[frb(sync)]
pub fn equalizer_device_levels(
    gains: Vec<f64>,
    centers_hz: Vec<f64>,
    min_level: i32,
    max_level: i32,
) -> Vec<i32> {
    crate::ffi::fail_safe(
        || equalizer::device_levels(&equalizer::held(&gains), &centers_hz, min_level, max_level),
        Vec::new,
    )
}

fn to_core(values: EqualizerValues) -> equalizer::Settings {
    equalizer::Settings {
        enabled: values.enabled,
        preset: match values.preset {
            EqualizerPreset::Flat => equalizer::Preset::Flat,
            EqualizerPreset::BassBoost => equalizer::Preset::BassBoost,
            EqualizerPreset::TrebleBoost => equalizer::Preset::TrebleBoost,
            EqualizerPreset::Vocal => equalizer::Preset::Vocal,
            EqualizerPreset::Custom => equalizer::Preset::Custom,
        },
        custom: equalizer::held(&values.custom),
    }
}

fn from_core(settings: equalizer::Settings) -> EqualizerValues {
    EqualizerValues {
        enabled: settings.enabled,
        preset: match settings.preset {
            equalizer::Preset::Flat => EqualizerPreset::Flat,
            equalizer::Preset::BassBoost => EqualizerPreset::BassBoost,
            equalizer::Preset::TrebleBoost => EqualizerPreset::TrebleBoost,
            equalizer::Preset::Vocal => EqualizerPreset::Vocal,
            equalizer::Preset::Custom => EqualizerPreset::Custom,
        },
        custom: settings.custom.to_vec(),
    }
}
