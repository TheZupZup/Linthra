//! The volume a track's ReplayGain asks for, as `ReplayGain.linearVolume`
//! (lib/core/models/replay_gain.dart) computed it
//! (test/fixtures/playback_policy_cases.txt).
//!
//! Three rules keep it safe: no gain means no change, a known peak caps the
//! gain so the loudest sample can't pass full scale, and the result never
//! goes above the ceiling (just_audio can't amplify), so a quiet track plays
//! at its own level and a loud one is turned down.

/// The ReplayGain numbers a track carries, each absent when untagged.
#[derive(Debug, Clone, Copy, Default)]
pub struct Gain {
    pub track_gain_db: Option<f64>,
    pub track_peak: Option<f64>,
    pub album_gain_db: Option<f64>,
    pub album_peak: Option<f64>,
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
