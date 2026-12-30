//! The volume a track's ReplayGain asks for, as `ReplayGain.linearVolume`
//! (lib/core/models/replay_gain.dart) computed it
//! (test/fixtures/playback_policy_cases.txt).
//!
//! Three rules keep it safe: no gain means no change, a known peak caps the
//! gain so the loudest sample can't pass full scale, and the result never
//! goes above the ceiling (just_audio can't amplify), so a quiet track plays
//! at its own level and a loud one is turned down.

use crate::subsonic::json::Value;

/// The ReplayGain numbers a track carries, each absent when untagged.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Gain {
    pub track_gain_db: Option<f64>,
    pub track_peak: Option<f64>,
    pub album_gain_db: Option<f64>,
    pub album_peak: Option<f64>,
}

/// A gain further from zero than this is a broken tag, not a loudness: what
/// taggers write for digital silence stays just under 65 dB, upwards.
const MAX_GAIN_DB: f64 = 60.0;
/// A peak above this is one written on another scale (0 to 32768, say).
const MAX_PEAK: f64 = 10.0;
/// From R128's reference loudness (-23 LUFS) to ReplayGain's (-18 LUFS).
const R128_TO_REPLAY_GAIN_DB: f64 = 5.0;

impl Gain {
    /// These numbers without the ones no real song has. A wrong gain would
    /// play the song next to silent, so it is better not to have one.
    pub fn plausible(self) -> Gain {
        let gain = |db: Option<f64>| db.filter(|db| db.abs() <= MAX_GAIN_DB);
        let peak = |peak: Option<f64>| peak.filter(|p| *p > 0.0 && *p <= MAX_PEAK);
        Gain {
            track_gain_db: gain(self.track_gain_db),
            track_peak: peak(self.track_peak),
            album_gain_db: gain(self.album_gain_db),
            album_peak: peak(self.album_peak),
        }
    }

    /// What a file's `REPLAYGAIN_*` tags say, or, for those it lacks, its
    /// `R128_*_GAIN` ones, which Opus files have in their place. `tag` finds
    /// a tag by its upper-case name.
    pub fn from_tags<'a>(tag: impl Fn(&str) -> Option<&'a str>) -> Gain {
        let gain = |name: &str, r128: &str| {
            tag(name)
                .and_then(decibels)
                .or_else(|| tag(r128).and_then(r128_decibels))
        };
        Gain {
            track_gain_db: gain("REPLAYGAIN_TRACK_GAIN", "R128_TRACK_GAIN"),
            track_peak: tag("REPLAYGAIN_TRACK_PEAK").and_then(number),
            album_gain_db: gain("REPLAYGAIN_ALBUM_GAIN", "R128_ALBUM_GAIN"),
            album_peak: tag("REPLAYGAIN_ALBUM_PEAK").and_then(number),
        }
        .plausible()
    }

    /// OpenSubsonic's `replayGain` object, which a saved session writes too.
    pub fn from_json(value: &Value) -> Gain {
        let number = |key: &str| value.get(key).and_then(Value::as_f64);
        Gain {
            track_gain_db: number("trackGain"),
            track_peak: number("trackPeak"),
            album_gain_db: number("albumGain"),
            album_peak: number("albumPeak"),
        }
        .plausible()
    }

    /// This, each number it lacks taken from `other`.
    pub fn or(self, other: Gain) -> Gain {
        Gain {
            track_gain_db: self.track_gain_db.or(other.track_gain_db),
            track_peak: self.track_peak.or(other.track_peak),
            album_gain_db: self.album_gain_db.or(other.album_gain_db),
            album_peak: self.album_peak.or(other.album_peak),
        }
    }
}

/// A gain as taggers write it: `-7.03 dB`, the unit optional.
fn decibels(value: &str) -> Option<f64> {
    let value = value.trim();
    let split = value
        .len()
        .checked_sub(2)
        .filter(|at| value.is_char_boundary(*at));
    let value = match split.map(|at| value.split_at(at)) {
        Some((number, unit)) if unit.eq_ignore_ascii_case("db") => number,
        _ => value,
    };
    number(value)
}

/// A decimal number, its point maybe a comma: some taggers write it as their
/// system's language does.
fn number(value: &str) -> Option<f64> {
    let value = value.trim().replace(',', ".");
    value.parse().ok().filter(|n: &f64| n.is_finite())
}

/// An `R128_*_GAIN` (RFC 7845): a whole number of 256ths of a decibel.
fn r128_decibels(value: &str) -> Option<f64> {
    let steps: i16 = value.trim().parse().ok()?;
    Some(f64::from(steps) / 256.0 + R128_TO_REPLAY_GAIN_DB)
}

/// Dart's `double.compareTo`: a total order where -0.0 is below 0.0 and
/// every NaN is above everything, itself included.
fn compare(a: f64, b: f64) -> std::cmp::Ordering {
    match (a.is_nan(), b.is_nan()) {
        (true, true) => std::cmp::Ordering::Equal,
        (true, false) => std::cmp::Ordering::Greater,
        (false, true) => std::cmp::Ordering::Less,
        _ => a.total_cmp(&b),
    }
}

/// `x` held between `low` and `high` as Dart's `clamp` does: by `compare`,
/// so a NaN comes out as `high` and -0.0 below a `low` of 0.0 as `low`.
fn clamp(x: f64, low: f64, high: f64) -> f64 {
    if compare(low, x).is_gt() {
        low
    } else if compare(high, x).is_lt() {
        high
    } else {
        x
    }
}

/// The smaller of two numbers, a NaN winning (Dart's `math.min`).
fn min(a: f64, b: f64) -> f64 {
    if a.is_nan() || b.is_nan() {
        f64::NAN
    } else if a < b {
        a
    } else {
        b
    }
}

/// The multiplier in `0.0..=max_volume` (itself held to `0.0..=1.0`) for
/// `gain`, against the album's reference when `album_mode`, falling back to
/// the other reference when the preferred one is untagged.
pub fn linear_volume(gain: Gain, album_mode: bool, max_volume: f64) -> f64 {
    let ceiling = clamp(max_volume, 0.0, 1.0);
    let (gain_db, peak) = if album_mode {
        (
            gain.album_gain_db.or(gain.track_gain_db),
            gain.album_peak.or(gain.track_peak),
        )
    } else {
        (
            gain.track_gain_db.or(gain.album_gain_db),
            gain.track_peak.or(gain.album_peak),
        )
    };
    let Some(gain_db) = gain_db else {
        return ceiling;
    };
    let mut linear = 10f64.powf(gain_db / 20.0);
    if let Some(peak) = peak.filter(|p| *p > 0.0) {
        linear = min(linear, 1.0 / peak);
    }
    clamp(linear, 0.0, ceiling)
}

#[cfg(test)]
mod tests {
    use super::*;

    const NONE: Gain = Gain {
        track_gain_db: None,
        track_peak: None,
        album_gain_db: None,
        album_peak: None,
    };

    fn track(gain_db: f64, peak: Option<f64>) -> f64 {
        let gain = Gain {
            track_gain_db: Some(gain_db),
            track_peak: peak,
            ..NONE
        };
        linear_volume(gain, false, 1.0)
    }

    #[track_caller]
    fn near(volume: f64, expected: f64) {
        assert!((volume - expected).abs() < 1e-3, "{volume}, not {expected}");
    }

    fn tagged(tags: &[(&str, &'static str)]) -> Gain {
        Gain::from_tags(|name| tags.iter().find(|(n, _)| *n == name).map(|(_, v)| *v))
    }

    #[test]
    fn gains_are_read_however_a_tagger_writes_them() {
        for text in ["-7.03 dB", "-7.03", " -7.03dB ", "-7,03 DB", "-7.030 db"] {
            let gain = tagged(&[("REPLAYGAIN_TRACK_GAIN", text)]);
            assert_eq!(gain.track_gain_db, Some(-7.03), "{text:?}");
        }
        let plus = tagged(&[("REPLAYGAIN_ALBUM_GAIN", "+2.5 dB")]);
        assert_eq!(plus.album_gain_db, Some(2.5));
        for text in [
            "",
            "dB",
            "loud",
            "NaN",
            "inf dB",
            "-7.03 dBé",
            "é",
            "-400 dB",
        ] {
            assert_eq!(tagged(&[("REPLAYGAIN_TRACK_GAIN", text)]), NONE, "{text:?}");
        }
    }

    #[test]
    fn a_peak_on_another_scale_is_left_out() {
        let peak = |text| tagged(&[("REPLAYGAIN_TRACK_PEAK", text)]).track_peak;
        assert_eq!(peak("0.988553"), Some(0.988553));
        assert_eq!(peak("1.21"), Some(1.21));
        for text in ["0", "-1", "32767", "x"] {
            assert_eq!(peak(text), None, "{text:?}");
        }
    }

    #[test]
    fn an_opus_gain_is_brought_to_the_same_reference() {
        let opus = tagged(&[("R128_TRACK_GAIN", "-3072"), ("R128_ALBUM_GAIN", "0")]);
        assert_eq!(opus.track_gain_db, Some(-7.0));
        assert_eq!(opus.album_gain_db, Some(5.0));
        // ReplayGain's own tag says it without converting.
        let both = tagged(&[
            ("R128_TRACK_GAIN", "-3072"),
            ("REPLAYGAIN_TRACK_GAIN", "-6.9 dB"),
        ]);
        assert_eq!(both.track_gain_db, Some(-6.9));
        assert_eq!(tagged(&[("R128_TRACK_GAIN", "99999")]), NONE);
        assert_eq!(tagged(&[("R128_TRACK_GAIN", "-1.5")]), NONE);
    }

    #[test]
    fn an_untagged_song_plays_as_it_is() {
        assert_eq!(linear_volume(NONE, false, 1.0), 1.0);
        let only_a_peak = Gain {
            track_peak: Some(0.9),
            ..NONE
        };
        assert_eq!(linear_volume(only_a_peak, true, 1.0), 1.0);
    }

    #[test]
    fn a_loud_song_is_turned_down_and_a_quiet_one_left_alone() {
        near(track(-6.0, None), 0.501);
        near(track(-20.0, None), 0.1);
        // The engine can't play louder than the file.
        assert_eq!(track(6.0, None), 1.0);
    }

    #[test]
    fn a_known_peak_never_clips() {
        // A peak at twice full scale has to come down to half.
        assert_eq!(track(0.0, Some(2.0)), 0.5);
        assert_eq!(track(60.0, Some(2.0)), 0.5);
        // One the gain already keeps clear of changes nothing.
        near(track(-6.0, Some(0.95)), 0.501);
        assert_eq!(track(3.0, Some(0.8)), 1.0);
    }

    #[test]
    fn a_half_tagged_song_uses_the_reference_it_has() {
        let both = Gain {
            track_gain_db: Some(-20.0),
            track_peak: Some(0.9),
            album_gain_db: Some(-40.0),
            album_peak: Some(0.9),
        };
        near(linear_volume(both, false, 1.0), 0.1);
        near(linear_volume(both, true, 1.0), 0.01);
        let track_only = Gain {
            album_gain_db: None,
            album_peak: None,
            ..both
        };
        near(linear_volume(track_only, true, 1.0), 0.1);
        let album_only = Gain {
            track_gain_db: None,
            track_peak: None,
            ..both
        };
        near(linear_volume(album_only, false, 1.0), 0.01);
    }

    #[test]
    fn whatever_the_tags_say_the_volume_stays_in_range() {
        let odd = [
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            -1e9,
            -1.0,
            0.0,
            1e9,
        ];
        for gain in odd {
            for peak in odd.map(Some).into_iter().chain([None]) {
                let volume = track(gain, peak);
                assert!(
                    (0.0..=1.0).contains(&volume),
                    "{gain} dB, {peak:?}: {volume}"
                );
            }
        }
    }
}
