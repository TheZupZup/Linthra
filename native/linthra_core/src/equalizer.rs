//! The five-band equalizer: its presets, what is saved of it, and what each
//! player is asked for.
//!
//! The bands sit where Android's own five-band equalizer has them. libmpv gets
//! them as five peaking filters. An Android device names its own bands, which
//! may be others or more of them, so the curve is read at each of those.
//!
//! Turning a band up can push a loud song past full scale. So the whole song
//! is turned down first, by as much as the curve adds where it adds most
//! ([headroom_db]). ReplayGain keeps its own place, on top of this.

use std::f64::consts::PI;

pub const BANDS: usize = 5;
/// The middle of each band, in Hz.
pub const FREQUENCIES: [f64; BANDS] = [60.0, 230.0, 910.0, 3600.0, 14000.0];
/// The most a band goes up or down, in dB.
pub const MAX_GAIN_DB: f64 = 12.0;

/// How wide a band is: about the two octaves to its neighbours.
const Q: f64 = 0.67;

pub type Gains = [f64; BANDS];

pub const FLAT: Gains = [0.0; BANDS];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Preset {
    Flat,
    BassBoost,
    TrebleBoost,
    Vocal,
    Custom,
}

const PRESETS: [(Preset, &str); 5] = [
    (Preset::Flat, "flat"),
    (Preset::BassBoost, "bass_boost"),
    (Preset::TrebleBoost, "treble_boost"),
    (Preset::Vocal, "vocal"),
    (Preset::Custom, "custom"),
];

/// What the listener chose. `custom` is kept while another preset plays.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Settings {
    pub enabled: bool,
    pub preset: Preset,
    pub custom: Gains,
}

pub const DEFAULTS: Settings = Settings {
    enabled: false,
    preset: Preset::Flat,
    custom: FLAT,
};

impl Settings {
    /// The gain of each band, whether the equalizer is on or not.
    pub fn gains(&self) -> Gains {
        match self.preset {
            Preset::Flat => FLAT,
            Preset::BassBoost => [6.0, 4.0, 0.0, 0.0, 0.0],
            Preset::TrebleBoost => [0.0, 0.0, 0.0, 4.0, 6.0],
            Preset::Vocal => [-3.0, 0.0, 3.0, 4.0, 1.0],
            Preset::Custom => held(&self.custom),
        }
    }

    /// The gains to play with, or None when the sound is left as it is.
    pub fn playing(&self) -> Option<Gains> {
        let gains = self.gains();
        (self.enabled && gains.iter().any(|gain| *gain != 0.0)).then_some(gains)
    }
}

/// Five usable gains from whatever was given: a missing or broken one is 0.
pub fn held(gains: &[f64]) -> Gains {
    std::array::from_fn(|band| match gains.get(band) {
        // `+ 0.0` turns -0.0 into 0.0.
        Some(gain) if gain.is_finite() => gain.clamp(-MAX_GAIN_DB, MAX_GAIN_DB) + 0.0,
        _ => 0.0,
    })
}

/// The settings as one line: a format number, on or off, the preset, the
/// custom gains.
pub fn write(settings: &Settings) -> String {
    let name = PRESETS
        .iter()
        .find(|(preset, _)| *preset == settings.preset)
        .map_or("flat", |(_, name)| name);
    let custom = held(&settings.custom).map(|gain| gain.to_string());
    format!(
        "1;{};{name};{}",
        if settings.enabled { "on" } else { "off" },
        custom.join(",")
    )
}

/// Reads what [write] wrote. Anything else is the defaults, so off.
pub fn read(stored: &str) -> Settings {
    parse(stored).unwrap_or(DEFAULTS)
}

fn parse(stored: &str) -> Option<Settings> {
    let mut parts = stored.split(';');
    if parts.next()? != "1" {
        return None;
    }
    let enabled = match parts.next()? {
        "on" => true,
        "off" => false,
        _ => return None,
    };
    let name = parts.next()?;
    let (preset, _) = PRESETS.iter().find(|(_, known)| *known == name)?;
    let custom: Vec<f64> = parts
        .next()?
        .split(',')
        .map(|gain| gain.parse().ok())
        .collect::<Option<_>>()?;
    if parts.next().is_some() || custom.len() != BANDS {
        return None;
    }
    Some(Settings {
        enabled,
        preset: *preset,
        custom: held(&custom),
    })
}

/// How much one band changes a tone of `frequency`, in dB. The filter is the
/// one libmpv plays with (ffmpeg's `equalizer`).
fn band_response_db(center: f64, gain_db: f64, frequency: f64, rate: f64) -> f64 {
    if gain_db == 0.0 || center >= rate / 2.0 {
        return 0.0;
    }
    let a = 10f64.powf(gain_db / 40.0);
    let w0 = 2.0 * PI * center / rate;
    let alpha = w0.sin() / (2.0 * Q);
    let w = 2.0 * PI * frequency / rate;
    // Both halves of the filter share b1 = a1 and have the form
    // (1 + k) - 2 cos(w0) z^-1 + (1 - k) z^-2.
    let power = |k: f64| {
        let (b0, b1, b2) = (1.0 + k, -2.0 * w0.cos(), 1.0 - k);
        let re = b0 + b1 * w.cos() + b2 * (2.0 * w).cos();
        let im = b1 * w.sin() + b2 * (2.0 * w).sin();
        re * re + im * im
    };
    10.0 * (power(alpha * a) / power(alpha / a)).log10()
}

/// How much the whole curve changes a tone of `frequency`, in dB.
fn response_db(gains: &Gains, frequency: f64, rate: f64) -> f64 {
    FREQUENCIES
        .iter()
        .zip(gains)
        .map(|(center, gain)| band_response_db(*center, *gain, frequency, rate))
        .sum()
}

/// How far to turn a song down before the curve, in dB (0 or more), so that
/// no tone comes out louder than it went in. Neighbouring bands add up, so
/// this can be more than the highest of them.
pub fn headroom_db(gains: &Gains) -> f64 {
    const STEPS: i32 = 480;
    let mut most = 0f64;
    for rate in [32_000.0, 44_100.0, 48_000.0, 96_000.0, 192_000.0] {
        for step in 0..=STEPS {
            // 20 Hz to 20 kHz, evenly to the ear.
            let frequency = 20.0 * 1000f64.powf(f64::from(step) / f64::from(STEPS));
            most = most.max(response_db(gains, frequency, rate));
        }
    }
    // Up to the next tenth, for what lies between two steps.
    (most * 10.0).ceil() / 10.0
}

/// What `headroom_db` is as a volume, 0 to 1.
pub fn headroom_volume(gains: &Gains) -> f64 {
    10f64.powf(-headroom_db(gains) / 20.0)
}

/// libmpv's `af` for `gains`: to floating point, down by the headroom, then
/// the bands. libmpv refuses a filter it doesn't know when it is written this
/// way, one by one, and plays on with what it had. A band above what a low
/// sample rate can hold is skipped by ffmpeg.
pub fn mpv_filters(gains: &Gains) -> String {
    let mut filters = format!(
        "format=format=floatp,lavfi-volume=volume={:.1}dB:precision=double",
        0.0 - headroom_db(gains)
    );
    for (frequency, gain) in FREQUENCIES.iter().zip(gains) {
        filters.push_str(&format!(
            ",lavfi-equalizer=f={frequency}:t=q:w={Q}:g={gain:.1}:r=f64"
        ));
    }
    filters
}

/// The level of each of a device's own bands, in the hundredths of a dB
/// Android counts in: the curve read at its middle, held to what the device
/// takes.
pub fn device_levels(gains: &Gains, centers_hz: &[f64], min: i32, max: i32) -> Vec<i32> {
    let (min, max) = (min.min(0), max.max(0));
    centers_hz
        .iter()
        .map(|center| ((gain_at(gains, *center) * 100.0).round() as i32).clamp(min, max))
        .collect()
}

/// The curve's height at `frequency`: straight lines between the bands, on
/// the scale the ear hears, and level past the first and the last.
fn gain_at(gains: &Gains, frequency: f64) -> f64 {
    if !frequency.is_finite() || frequency <= 0.0 {
        return 0.0;
    }
    let above = FREQUENCIES.iter().position(|band| frequency <= *band);
    match above {
        Some(0) => gains[0],
        None => gains[BANDS - 1],
        Some(high) => {
            let low = high - 1;
            let way =
                (frequency / FREQUENCIES[low]).ln() / (FREQUENCIES[high] / FREQUENCIES[low]).ln();
            gains[low] + (gains[high] - gains[low]) * way
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL: [Preset; 5] = [
        Preset::Flat,
        Preset::BassBoost,
        Preset::TrebleBoost,
        Preset::Vocal,
        Preset::Custom,
    ];

    fn on(preset: Preset, custom: Gains) -> Settings {
        Settings {
            enabled: true,
            preset,
            custom,
        }
    }

    /// Curves worth trying: the presets, the extremes and a spread of others.
    fn curves() -> Vec<Gains> {
        let mut curves: Vec<Gains> = ALL.iter().map(|p| on(*p, FLAT).gains()).collect();
        curves.extend([
            [12.0; BANDS],
            [-12.0; BANDS],
            [12.0, -12.0, 12.0, -12.0, 12.0],
        ]);
        let mut seed = 7u32;
        for _ in 0..60 {
            curves.push(std::array::from_fn(|_| {
                seed = seed.wrapping_mul(1_103_515_245).wrapping_add(12_345);
                f64::from((seed >> 16) % 25) - 12.0
            }));
        }
        curves
    }

    #[test]
    fn it_is_off_and_flat_until_asked() {
        const { assert!(!DEFAULTS.enabled) };
        assert_eq!(DEFAULTS.playing(), None);
        assert_eq!(on(Preset::Flat, [5.0; BANDS]).playing(), None);
        assert_eq!(on(Preset::Custom, FLAT).playing(), None);
        let off = Settings {
            enabled: false,
            ..on(Preset::BassBoost, FLAT)
        };
        assert_eq!(off.playing(), None);
        assert!(on(Preset::BassBoost, FLAT).playing().is_some());
    }

    #[test]
    fn what_is_saved_reads_back() {
        for enabled in [true, false] {
            for preset in ALL {
                for custom in curves() {
                    let settings = Settings {
                        enabled,
                        preset,
                        custom,
                    };
                    assert_eq!(read(&write(&settings)), settings);
                }
            }
        }
        assert_eq!(
            write(&on(Preset::Custom, [1.5, 0.0, -2.0, 0.0, 12.0])),
            "1;on;custom;1.5,0,-2,0,12"
        );
    }

    #[test]
    fn a_broken_record_is_off() {
        for stored in [
            "",
            "on",
            "2;on;flat;0,0,0,0,0",
            "1;yes;flat;0,0,0,0,0",
            "1;on;loud;0,0,0,0,0",
            "1;on;custom",
            "1;on;custom;1,2,3",
            "1;on;custom;1,2,3,4,5,6",
            "1;on;custom;1,2,x,4,5",
            "1;on;custom;1,2,3,4,5;more",
        ] {
            assert_eq!(read(stored), DEFAULTS, "{stored:?}");
        }
    }

    #[test]
    fn a_gain_no_slider_gives_is_held() {
        let read = read("1;on;custom;99,-99,NaN,inf,-0");
        assert_eq!(read.custom, [12.0, -12.0, 0.0, 0.0, 0.0]);
        assert!(read.custom[4].is_sign_positive());
        assert_eq!(held(&[3.0]), [3.0, 0.0, 0.0, 0.0, 0.0]);
    }

    #[test]
    fn no_tone_comes_out_louder_than_it_went_in() {
        for gains in curves() {
            let headroom = headroom_db(&gains);
            for rate in [32_000.0, 44_100.0, 48_000.0, 96_000.0, 192_000.0] {
                for frequency in (20..20_000).step_by(37).map(f64::from) {
                    if frequency >= rate / 2.0 {
                        break;
                    }
                    let left = response_db(&gains, frequency, rate) - headroom;
                    assert!(left < 0.1, "{gains:?} at {frequency} of {rate}: {left}");
                }
            }
        }
    }

    #[test]
    fn a_song_is_turned_down_no_more_than_the_curve_needs() {
        assert_eq!(headroom_db(&FLAT), 0.0);
        assert_eq!(headroom_db(&[-6.0, 0.0, -3.0, 0.0, -12.0]), 0.0);
        assert_eq!(headroom_volume(&[-6.0; BANDS]), 1.0);
        for gains in curves() {
            let highest = gains.iter().copied().fold(0.0, f64::max);
            let headroom = headroom_db(&gains);
            assert!(headroom <= highest + 6.0, "{gains:?}: {headroom}");
            assert!((0.0..=1.0).contains(&headroom_volume(&gains)));
        }
        let bass = headroom_db(&on(Preset::BassBoost, FLAT).gains());
        assert!((6.0..8.0).contains(&bass), "{bass}");
    }

    #[test]
    fn libmpv_turns_down_before_it_turns_up() {
        assert_eq!(
            mpv_filters(&[6.0, 0.0, 0.0, 0.0, -1.5]),
            "format=format=floatp,\
             lavfi-volume=volume=-6.0dB:precision=double,\
             lavfi-equalizer=f=60:t=q:w=0.67:g=6.0:r=f64,\
             lavfi-equalizer=f=230:t=q:w=0.67:g=0.0:r=f64,\
             lavfi-equalizer=f=910:t=q:w=0.67:g=0.0:r=f64,\
             lavfi-equalizer=f=3600:t=q:w=0.67:g=0.0:r=f64,\
             lavfi-equalizer=f=14000:t=q:w=0.67:g=-1.5:r=f64"
        );
    }

    #[test]
    fn libmpv_plays_a_flat_curve_as_it_is() {
        let flat = mpv_filters(&FLAT);
        assert!(flat.contains("volume=0.0dB"));
        assert_eq!(flat.matches("g=0.0:").count(), BANDS);
    }

    #[test]
    fn a_device_with_the_same_bands_gets_the_gains() {
        let gains = [6.0, 4.0, 0.0, -1.5, 12.0];
        assert_eq!(
            device_levels(&gains, &FREQUENCIES, -1500, 1500),
            [600, 400, 0, -150, 1200]
        );
        assert_eq!(
            device_levels(&gains, &FREQUENCIES, -100, 1000),
            [600, 400, 0, -100, 1000]
        );
    }

    #[test]
    fn a_device_with_other_bands_gets_the_same_curve() {
        let gains = [6.0, 0.0, 0.0, 0.0, 6.0];
        let ten = [
            31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
        ];
        let levels = device_levels(&gains, &ten, -1500, 1500);
        assert_eq!(levels[0], 600);
        assert!((500..600).contains(&levels[1]));
        assert!((200..350).contains(&levels[2]));
        assert_eq!(levels[3..6], [0, 0, 0]);
        assert_eq!(levels[9], 600);
        assert_eq!(
            device_levels(&gains, &[60.0, 1000.0], -1500, 1500),
            [600, 0]
        );
    }

    #[test]
    fn whatever_a_device_says_its_levels_stay_in_range() {
        let odd = [f64::NAN, f64::INFINITY, -1.0, 0.0, 1e12];
        for (min, max) in [(-1500, 1500), (1500, -1500), (0, 0), (i32::MIN, i32::MAX)] {
            let levels = device_levels(&[12.0; BANDS], &odd, min, max);
            assert_eq!(levels.len(), odd.len());
            assert!(levels.iter().all(|l| (0..=1200).contains(l)));
        }
        assert!(device_levels(&FLAT, &[], -1500, 1500).is_empty());
    }
}
