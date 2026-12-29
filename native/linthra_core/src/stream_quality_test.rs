//! The quality rules, one situation at a time, then whole listening sessions
//! over pretend links.

use crate::stream_quality::{kbps_of, Pick, Planner, Quality, Report};

const MIN: i64 = 60_000;
/// A CD track as FLAC.
const FLAC: Option<f64> = Some(900.0);

/// A planner that has measured `kbps`.
fn on_link(quality: Quality, kbps: f64) -> Planner {
    let mut planner = Planner::new(quality);
    planner.measured(&steady(kbps));
    planner
}

/// Two seconds of a steady read at `kbps`.
fn steady(kbps: f64) -> Vec<(i64, u64)> {
    (0..=20)
        .map(|i| (100 + i * 100, (kbps / 8.0 * (i * 100) as f64) as u64 + 1))
        .collect()
}

fn max(pick: Pick) -> Option<u32> {
    pick.max_kbps
}

fn playing(stream: u32, position_ms: i64, buffered_ms: i64) -> Report {
    Report {
        stream,
        position_ms,
        buffered_ms,
        duration_ms: 4 * MIN,
        playing: true,
        waiting: false,
    }
}

#[test]
fn each_choice_asks_for_what_it_says() {
    for (quality, expected) in [
        (Quality::DataSaver, Some(64)),
        (Quality::Standard, Some(128)),
        (Quality::High, Some(256)),
        (Quality::Original, None),
    ] {
        let mut planner = on_link(quality, 100_000.0);
        assert!(!planner.wants_measure() && !planner.weighs_original());
        assert_eq!(max(planner.pick(None, 0)), expected, "{quality:?}");
        assert_eq!(max(planner.pick(FLAC, 0)), expected, "{quality:?}");
    }
}

#[test]
fn a_fixed_choice_never_follows_the_link() {
    let mut planner = on_link(Quality::High, 40.0);
    let pick = planner.pick(FLAC, 0);
    planner.engine(playing(pick.stream, 0, 0), 0);
    planner.engine(playing(pick.stream, 5_000, 5_000), 5_000);
    let mut dry = playing(pick.stream, 5_000, 5_000);
    dry.waiting = true;
    planner.engine(dry, 5_100);
    planner.engine(playing(pick.stream, 5_000, 7_000), 9_000);
    assert_eq!(max(planner.pick(FLAC, 10_000)), Some(256));
    assert_eq!(planner.round(), 0);
}

#[test]
fn a_song_already_small_enough_is_not_converted() {
    assert_eq!(max(on_link(Quality::High, 9e9).pick(Some(192.0), 0)), None);
    assert_eq!(
        max(on_link(Quality::Automatic, 200.0).pick(Some(96.0), 0)),
        None
    );
    assert_eq!(
        max(on_link(Quality::Automatic, 200.0).pick(Some(320.0), 0)),
        Some(64)
    );
}

#[test]
fn automatic_leaves_headroom_at_every_speed() {
    for (link, expected) in [
        (64.0, Some(32)),
        (128.0, Some(64)),
        (200.0, Some(64)),
        (512.0, Some(256)),
        (1_000.0, Some(256)),
        (2_000.0, None),
    ] {
        let mut planner = on_link(Quality::Automatic, link);
        assert_eq!(max(planner.pick(FLAC, 0)), expected, "{link} kbps");
    }
    // Nothing is too slow to try, and an unknown original is taken as large.
    assert_eq!(
        max(on_link(Quality::Automatic, 5.0).pick(FLAC, 0)),
        Some(32)
    );
    assert_eq!(
        max(on_link(Quality::Automatic, 2_000.0).pick(None, 0)),
        Some(256)
    );
    assert_eq!(
        max(on_link(Quality::Automatic, 2_600.0).pick(None, 0)),
        None
    );
}

#[test]
fn without_a_measurement_automatic_starts_in_the_middle() {
    let mut planner = Planner::new(Quality::Automatic);
    assert!(planner.wants_measure() && planner.weighs_original());
    planner.measured(&[]);
    planner.measured(&[(500, 0)]);
    assert!(planner.wants_measure());
    assert_eq!(max(planner.pick(FLAC, 0)), Some(128));
}

#[test]
fn a_link_at_the_edge_does_not_change_the_quality_back_and_forth() {
    // 128 kbps needs 205; coming from 64 it needs 256.
    let mut planner = on_link(Quality::Automatic, 210.0);
    assert_eq!(max(planner.pick(FLAC, 0)), Some(128));
    for _ in 0..5 {
        planner.measured(&steady(190.0));
    }
    assert_eq!(max(planner.pick(FLAC, 0)), Some(64));
    for _ in 0..10 {
        planner.measured(&steady(240.0));
    }
    assert_eq!(max(planner.pick(FLAC, 0)), Some(64));
    for _ in 0..10 {
        planner.measured(&steady(300.0));
    }
    assert_eq!(max(planner.pick(FLAC, 0)), Some(128));
}

/// Plays `stream` for ten seconds from `at`, then lets it run dry for
/// `dry` ms.
fn run_dry(planner: &mut Planner, stream: u32, at: i64, dry: i64) -> i64 {
    for s in 0..=10 {
        planner.engine(playing(stream, s * 1_000, s * 1_000 + 500), at + s * 1_000);
    }
    let mut report = playing(stream, 10_500, 10_500);
    report.waiting = true;
    planner.engine(report, at + 10_500);
    planner.engine(playing(stream, 10_500, 13_000), at + 10_500 + dry);
    at + 10_500 + dry
}

#[test]
fn a_stop_steps_down_and_stays_there_a_while() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    let pick = planner.pick(FLAC, 0);
    assert_eq!(max(pick), None);
    let now = run_dry(&mut planner, pick.stream, 0, 4_000);
    assert_eq!(planner.round(), 1, "what was prepared is asked for again");
    // Even if everything measured afterwards looks good.
    for _ in 0..20 {
        planner.measured(&steady(5_000.0));
    }
    assert_eq!(max(planner.pick(FLAC, now)), Some(256));
    assert_eq!(max(planner.pick(FLAC, now + 2 * MIN)), Some(256));
    assert_eq!(max(planner.pick(FLAC, now + 4 * MIN)), None);
}

#[test]
fn a_quality_that_keeps_stopping_is_left_alone_for_longer() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    let mut now = 0;
    for expected in [3, 6, 12, 24, 30, 30] {
        for _ in 0..20 {
            planner.measured(&steady(5_000.0));
        }
        let pick = planner.pick(FLAC, now);
        assert_eq!(max(pick), None);
        now = run_dry(&mut planner, pick.stream, now, 2_000);
        for _ in 0..20 {
            planner.measured(&steady(5_000.0));
        }
        assert_eq!(max(planner.pick(FLAC, now + expected * MIN - 1)), Some(256));
        now += expected * MIN;
    }
    // A long calm starts over.
    now += 11 * MIN;
    let pick = planner.pick(FLAC, now);
    now = run_dry(&mut planner, pick.stream, now, 2_000);
    for _ in 0..20 {
        planner.measured(&steady(5_000.0));
    }
    assert_eq!(max(planner.pick(FLAC, now + 3 * MIN)), None);
}

#[test]
fn a_blip_a_seek_and_a_pause_are_not_stops() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    let pick = planner.pick(FLAC, 0);
    let mut now = run_dry(&mut planner, pick.stream, 0, 400);

    // A seek, then five seconds of filling.
    planner.engine(playing(pick.stream, 20_000, 21_000), now + 9_500);
    let mut sought = playing(pick.stream, 120_000, 120_000);
    sought.waiting = true;
    planner.engine(sought, now + 9_700);
    planner.engine(playing(pick.stream, 120_000, 125_000), now + 14_700);
    now += 14_700;

    // Waiting while paused: nobody is hearing it.
    for s in 1..=5 {
        planner.engine(
            playing(pick.stream, 120_000 + s * 1_000, 126_000 + s * 1_000),
            now + s * 1_000,
        );
    }
    let mut paused = playing(pick.stream, 125_000, 125_000);
    paused.waiting = true;
    paused.playing = false;
    planner.engine(paused, now + 5_100);
    planner.engine(playing(pick.stream, 125_000, 130_000), now + 60_000);
    assert_eq!(planner.round(), 0);
}

#[test]
fn a_stream_that_never_comes_back_counts_when_it_is_opened_again() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    let pick = planner.pick(FLAC, 0);
    for s in 0..=10 {
        planner.engine(playing(pick.stream, s * 1_000, s * 1_000 + 500), s * 1_000);
    }
    let mut dry = playing(pick.stream, 10_500, 10_500);
    dry.waiting = true;
    planner.engine(dry, 10_500);
    // Nothing more from the player: the recovery just asks for the song again.
    assert_eq!(max(planner.pick(FLAC, 41_000)), Some(256));
}

#[test]
fn the_buffer_filling_tells_the_speed() {
    // A 64 kbps stream filling three times faster than it plays: 192 kbps.
    let mut planner = on_link(Quality::Automatic, 128.0);
    let pick = planner.pick(FLAC, 0);
    assert_eq!(max(pick), Some(64));
    for t in 0..=10 {
        planner.engine(playing(pick.stream, t * 1_000, t * 3_000), t * 1_000);
    }
    let link = planner.link_kbps().unwrap();
    assert!((150.0..=192.0).contains(&link), "{link}");
}

#[test]
fn a_full_buffer_says_nothing_about_the_speed() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    let pick = planner.pick(FLAC, 0);
    // Far ahead, and from then on fed just as fast as it plays.
    for t in 0..=120 {
        planner.engine(
            playing(pick.stream, t * 1_000, 40_000 + t * 1_000),
            t * 1_000,
        );
    }
    // The same once all of it is in.
    for t in 121..=239 {
        planner.engine(playing(pick.stream, t * 1_000, 4 * MIN), t * 1_000);
    }
    assert!(planner.link_kbps().unwrap() > 4_900.0);
}

#[test]
fn a_lost_connection_is_not_a_slow_link() {
    let mut planner = on_link(Quality::Automatic, 1_000.0);
    let pick = planner.pick(FLAC, 0);
    let before = planner.link_kbps().unwrap();
    for t in 0..=9 {
        planner.engine(playing(pick.stream, t * 1_000, 10_000), t * 1_000);
    }
    assert_eq!(planner.link_kbps(), Some(before));
}

#[test]
fn a_converted_song_counts_for_what_it_really_takes() {
    let mut planner = on_link(Quality::Automatic, 200.0);
    let pick = planner.pick(FLAC, 0);
    // Navidrome's Opus at 64 comes out at 46 for some songs.
    planner.sized(pick.stream, 1_373_425, 240_000);
    assert_eq!(kbps_of(1_373_425, 240_000).unwrap().round(), 46.0);
    for t in 0..=10 {
        planner.engine(playing(pick.stream, t * 1_000, t * 2_000), t * 1_000);
    }
    let link = planner.link_kbps().unwrap();
    assert!((91.0..=115.0).contains(&link), "{link}");
}

/// Plays `stream` for `seconds` with all of it in the buffer, from `at`, and
/// says after how many of them the next song was due.
fn plays_whole(planner: &mut Planner, stream: u32, at: i64, seconds: i64) -> Vec<i64> {
    (0..=seconds)
        .filter(|s| planner.engine(playing(stream, s * 1_000, 4 * MIN), at + s * 1_000))
        .collect()
}

#[test]
fn the_next_song_is_due_once_this_one_is_all_there() {
    let mut planner = on_link(Quality::Automatic, 200.0);
    let pick = planner.pick(FLAC, 0);
    for t in 0..=60 {
        assert!(!planner.engine(playing(pick.stream, t * 1_000, t * 2_000), t * 1_000));
    }
    let mut report = playing(pick.stream, 61_000, 4 * MIN);
    report.playing = false;
    assert!(!planner.engine(report, 61_000), "paused");
    report.playing = true;
    let mut silent = report;
    silent.waiting = true;
    assert!(!Planner::new(Quality::Automatic).engine(silent, 0));
    assert!(planner.engine(report, 62_000));
    assert!(!planner.engine(report, 62_500), "once is enough");
}

#[test]
fn someone_skipping_through_songs_fetches_none_ahead() {
    let mut planner = on_link(Quality::Automatic, 50_000.0);
    let pick = planner.pick(FLAC, 0);
    assert_eq!(plays_whole(&mut planner, pick.stream, 0, 60), [10]);
    // From near the end, there is no time to wait.
    let pick = planner.pick(FLAC, 0);
    let report = playing(pick.stream, 4 * MIN - 8_000, 4 * MIN);
    assert!(planner.engine(report, 100_000));
}

#[test]
fn a_long_mix_gets_the_next_one_ready_near_its_end() {
    let mut planner = on_link(Quality::DataSaver, 50_000.0);
    let pick = planner.pick(FLAC, 0);
    let due: Vec<i64> = (0..=60)
        .filter(|&minute| {
            let mut report = playing(pick.stream, minute * MIN, 60 * MIN);
            report.duration_ms = 60 * MIN;
            planner.engine(report, minute * MIN)
        })
        .collect();
    assert_eq!(due, [55]);
}

#[test]
fn a_song_on_the_device_is_followed_too() {
    let mut planner = Planner::new(Quality::Automatic);
    assert_eq!(plays_whole(&mut planner, 0, 0, 60), [10]);
}

#[test]
fn what_came_in_ahead_does_not_count_as_speed() {
    for ahead in [false, true] {
        let mut planner = on_link(Quality::Automatic, 200.0);
        let pick = planner.pick(FLAC, 0);
        if ahead {
            planner.opened_ahead(pick.stream);
        }
        // 60 seconds of it are there at once, then it goes on at 192 kbps.
        planner.engine(playing(pick.stream, 0, 0), 0);
        for t in 1..=60 {
            let buffered = (10_000 + t * 3_000).min(4 * MIN);
            planner.engine(playing(pick.stream, t * 500, buffered), t * 500);
        }
        let link = planner.link_kbps().unwrap();
        assert_eq!(link > 300.0, !ahead, "{link}");
    }
}

#[test]
fn songs_that_come_in_ahead_do_not_freeze_the_quality() {
    let mut planner = on_link(Quality::Automatic, 200.0);
    let mut now = 0;
    let mut measured = 0;
    let mut picks = Vec::new();
    for _ in 0..8 {
        let pick = planner.pick(FLAC, now);
        planner.opened_ahead(pick.stream);
        picks.push(max(pick));
        let round = planner.round();
        assert_eq!(plays_whole(&mut planner, pick.stream, now, 239), [10]);
        if planner.wants_measure() {
            measured += 1;
            assert_ne!(planner.round(), round, "what was prepared is asked again");
            // The link is a much better one by now.
            planner.measured(&steady(5_000.0));
            assert!(!planner.wants_measure());
        }
        now += 4 * MIN;
    }
    assert_eq!(measured, 2, "not at every song");
    assert_eq!(picks[0], Some(64));
    assert_eq!(picks[7], None);
}

#[test]
fn a_fixed_choice_never_times_the_link_again() {
    let mut planner = Planner::new(Quality::High);
    for song in 0..5 {
        let pick = planner.pick(FLAC, 0);
        plays_whole(&mut planner, pick.stream, song * 4 * MIN, 239);
    }
    assert_eq!((planner.wants_measure(), planner.round()), (false, 0));
}

#[test]
fn another_network_or_server_starts_over() {
    let mut planner = on_link(Quality::Automatic, 100.0);
    planner.pick(FLAC, 0);
    planner.network_changed();
    assert!(planner.wants_measure());
    assert_eq!(planner.round(), 1);
    planner.measured(&steady(5_000.0));
    assert_eq!(max(planner.pick(FLAC, 0)), None, "no step at a time");
    planner.settled(false);
    planner.settled(false);
    planner.server_changed();
    assert!(planner.settle_wait(5_000).is_some());
}

#[test]
fn the_wait_for_a_conversion_is_bounded() {
    let waits = |planner: &Planner| {
        let (mut waited, mut asks) = (0, 0);
        while let Some(ms) = planner.settle_wait(waited) {
            assert!(ms > 0);
            waited += ms;
            asks += 1;
        }
        (waited, asks)
    };
    let mut planner = Planner::new(Quality::DataSaver);
    let (waited, asks) = waits(&planner);
    assert_eq!(waited, 12_000);
    assert!(asks < 25, "{asks}");
    planner.settled(false);
    assert_eq!(waits(&planner).0, 12_000);
    planner.settled(false);
    assert_eq!(waits(&planner).0, 1_500);
    planner.settled(true);
    assert_eq!(waits(&planner).0, 12_000);
}

#[test]
fn a_distant_server_is_not_taken_for_a_slow_one() {
    // 600 ms away on a fast link: 14 KB, 28, 56 and so on per round trip.
    let mut points = Vec::new();
    let mut total = 0;
    for trip in 0..4u32 {
        total += 14_000u64 << trip;
        points.push((1_200 + i64::from(trip) * 600, total));
    }
    let mut planner = Planner::new(Quality::Automatic);
    planner.measured(&points);
    assert!(
        planner.link_kbps().unwrap() > 900.0,
        "{:?}",
        planner.link_kbps()
    );

    // A small file in one piece: at least the request itself was timed.
    let mut planner = Planner::new(Quality::Automatic);
    planner.measured(&[(10, 200_000)]);
    assert!(planner.link_kbps().unwrap() > 100_000.0);
}

#[test]
fn a_device_too_busy_to_read_does_not_make_the_link_fast() {
    // 64 kbps, read late: at the start of it, or halfway.
    for points in [
        [
            (1_200, 1_448),
            (1_210, 9_600),
            (1_800, 14_400),
            (2_500, 20_000),
        ],
        [
            (200, 1_448),
            (1_240, 2_896),
            (1_300, 10_400),
            (2_500, 20_000),
        ],
        [
            (3_700, 1_448),
            (3_710, 20_000),
            (3_800, 30_000),
            (4_100, 32_800),
        ],
    ] {
        let mut planner = Planner::new(Quality::Automatic);
        planner.measured(&points);
        assert!(max(planner.pick(FLAC, 0)).unwrap() <= 64, "{points:?}");
    }
    // Stopped after the first packets, which a link of any speed lets through.
    for points in [&[(69, 4_046), (231, 5_494)][..], &[(60, 5_494)]] {
        let mut planner = Planner::new(Quality::Automatic);
        planner.measured(points);
        assert!(max(planner.pick(FLAC, 0)).unwrap() <= 64, "{points:?}");
    }
}

// --- Whole sessions ------------------------------------------------------------

/// A small repeatable source of chance.
struct Dice(u64);

impl Dice {
    fn roll(&mut self) -> f64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
}

/// What a session came to.
#[derive(Debug, Default)]
struct Heard {
    picks: Vec<Option<u32>>,
    /// Stops for want of data, and how long they took together.
    stops: usize,
    silent_ms: i64,
}

/// Plays `songs` four-minute songs of `original` kbps over `link` (kbps at a
/// time), `latency` ms away, with an engine that starts at 2 s of buffer,
/// starts again at 5 s and reads two minutes ahead, reporting twice a second.
fn listen(
    planner: &mut Planner,
    songs: usize,
    original: f64,
    latency: i64,
    link: &mut dyn FnMut(i64) -> f64,
) -> Heard {
    const TICK: i64 = 100;
    let length = 4 * MIN;
    let mut now = 0;
    let mut heard = Heard::default();
    for _ in 0..songs {
        if planner.wants_measure() {
            let (start, mut bytes, mut points) = (now, 0.0, Vec::new());
            now += latency;
            while now - start - latency < 2_000 && bytes < 262_144.0 {
                bytes += link(now) / 8.0 * TICK as f64;
                now += TICK;
                points.push((now - start, bytes as u64));
            }
            planner.measured(&points);
        }
        let pick = planner.pick(Some(original), now);
        heard.picks.push(pick.max_kbps);
        let kbps = pick.max_kbps.map_or(original, f64::from);
        now += 2 * latency;
        let (mut position, mut buffered) = (0i64, 0.0f64);
        let (mut started, mut dry, mut reading) = (false, true, true);
        while position < length {
            let ahead = buffered - position as f64;
            reading = if reading {
                ahead < 120_000.0
            } else {
                ahead < 30_000.0
            };
            if reading {
                buffered = (buffered + link(now) / kbps * TICK as f64).min(length as f64);
            }
            let ahead = buffered - position as f64;
            let enough = if started { 5_000.0 } else { 2_000.0 };
            if dry && (ahead >= enough || buffered >= length as f64) {
                (started, dry) = (true, false);
            } else if !dry && ahead < TICK as f64 && buffered < length as f64 {
                dry = true;
                heard.stops += 1;
            }
            if !dry {
                position += TICK;
            } else if started {
                heard.silent_ms += TICK;
            }
            now += TICK;
            if now % 500 < TICK {
                planner.engine(
                    Report {
                        stream: pick.stream,
                        position_ms: position,
                        buffered_ms: buffered as i64,
                        duration_ms: length,
                        playing: true,
                        waiting: dry,
                    },
                    now,
                );
            }
        }
    }
    heard
}

fn changes(picks: &[Option<u32>]) -> usize {
    picks.windows(2).filter(|w| w[0] != w[1]).count()
}

#[test]
fn a_steady_link_never_stops_and_keeps_its_quality() {
    for kbps in [64.0, 128.0, 200.0, 512.0, 1_000.0] {
        for latency in [20, 600] {
            let mut planner = Planner::new(Quality::Automatic);
            let heard = listen(&mut planner, 10, 900.0, latency, &mut |_| kbps);
            assert_eq!(heard.stops, 0, "{kbps} kbps: {heard:?}");
            assert_eq!(changes(&heard.picks), 0, "{kbps} kbps: {heard:?}");
        }
    }
}

#[test]
fn the_original_would_have_stopped_on_those_links() {
    // The reason for all this, and that the pretend engine does run dry.
    for kbps in [64.0, 128.0, 200.0, 512.0] {
        let mut planner = Planner::new(Quality::Original);
        let heard = listen(&mut planner, 1, 900.0, 20, &mut |_| kbps);
        assert!(heard.stops > 20, "{kbps} kbps: {}", heard.stops);
    }
}

#[test]
fn an_unsteady_link_rarely_stops_and_does_not_flap() {
    for kbps in [64.0, 128.0, 200.0, 512.0, 1_000.0] {
        let (mut stops, mut changed) = (0, 0);
        for seed in 1..=20u64 {
            let mut dice = Dice(seed * 7_919);
            // Between 40 % and 160 %, for a few seconds at a time, and one
            // tick in 20 lost altogether.
            let mut level = (0, 1.0);
            let mut link = |now: i64| {
                if now >= level.0 {
                    level = (
                        now + 2_000 + (dice.roll() * 6_000.0) as i64,
                        0.4 + dice.roll() * 1.2,
                    );
                }
                if dice.roll() < 0.05 {
                    0.0
                } else {
                    kbps * level.1
                }
            };
            let heard = listen(
                &mut Planner::new(Quality::Automatic),
                10,
                900.0,
                200,
                &mut link,
            );
            stops += heard.stops;
            changed += changes(&heard.picks);
        }
        // 200 songs each.
        assert!(stops <= 20, "{kbps} kbps: {stops} stops");
        assert!(changed <= 80, "{kbps} kbps: {changed} changes");
    }
}

#[test]
fn a_link_that_slows_down_is_followed_within_a_song() {
    let mut planner = Planner::new(Quality::Automatic);
    let mut link = |now: i64| if now < 10 * MIN { 5_000.0 } else { 200.0 };
    let heard = listen(&mut planner, 8, 900.0, 50, &mut link);
    assert_eq!(heard.picks[0], None);
    let slow = heard
        .picks
        .iter()
        .position(Option::is_some)
        .expect("steps down");
    assert!(slow <= 4, "{heard:?}");
    assert!(
        heard.picks[slow + 1..]
            .iter()
            .all(|p| p.is_some_and(|k| k <= 128)),
        "{heard:?}"
    );
}

#[test]
fn a_link_that_gets_better_is_used() {
    let mut planner = Planner::new(Quality::Automatic);
    let mut link = |now: i64| if now < 6 * MIN { 200.0 } else { 5_000.0 };
    let heard = listen(&mut planner, 8, 900.0, 50, &mut link);
    assert_eq!(heard.picks[0], Some(64));
    assert_eq!(*heard.picks.last().unwrap(), None, "{heard:?}");
    assert_eq!(heard.stops, 0);
}

#[test]
fn short_losses_of_the_network_are_ridden_out() {
    // Fifteen seconds without anything every two minutes.
    let mut planner = Planner::new(Quality::Automatic);
    let mut link = |now: i64| {
        if now % (2 * MIN) > 105_000 {
            0.0
        } else {
            200.0
        }
    };
    let heard = listen(&mut planner, 10, 900.0, 100, &mut link);
    assert!(heard.stops <= 1, "{heard:?}");
    assert!(changes(&heard.picks) <= 2, "{heard:?}");
}

#[test]
fn nothing_the_player_says_breaks_it() {
    for seed in 1..=2_000u64 {
        let mut dice = Dice(seed * 104_729);
        let mut planner = Planner::new(Quality::Automatic);
        let mut now = 0;
        for _ in 0..200 {
            now += (dice.roll() * 20_000.0) as i64;
            let mut some = |most: f64| (dice.roll() * most) as i64 - 1_000;
            let report = Report {
                stream: some(20_000.0).unsigned_abs() as u32 % 20,
                position_ms: some(300_000.0),
                buffered_ms: some(300_000.0),
                duration_ms: some(300_000.0),
                playing: some(4_000.0) > 0,
                waiting: some(4_000.0) > 0,
            };
            planner.engine(report, now);
            if dice.roll() < 0.2 {
                let original = (dice.roll() < 0.7).then(|| dice.roll() * 3_000.0);
                let pick = planner.pick(original, now);
                planner.sized(
                    pick.stream,
                    (dice.roll() * 1e7) as u64,
                    some_length(&mut dice),
                );
            }
            if dice.roll() < 0.05 {
                planner.network_changed();
            }
            assert!(planner.link_kbps().is_none_or(|k| k.is_finite() && k > 0.0));
        }
    }
}

fn some_length(dice: &mut Dice) -> i64 {
    (dice.roll() * 400_000.0) as i64 - 1_000
}

#[test]
fn a_read_held_up_halfway_is_not_taken_for_a_fast_link() {
    // As timed on a 1,000 kbps link that lost a packet at 979 ms: all that
    // waited behind it came in at once.
    let mut points: Vec<(i64, u64)> = (0..79).map(|i| (30 + i * 12, 1_448 * i as u64)).collect();
    points.extend((0..=43).map(|i| (1_512 + i * 12, 113_000 + 2_840 * i as u64)));
    let mut planner = Planner::new(Quality::Automatic);
    planner.measured(&points);
    let link = planner.link_kbps().unwrap();
    assert!((800.0..1_050.0).contains(&link), "{link}");
}

#[test]
fn a_link_that_slows_down_takes_back_what_was_prepared() {
    let mut planner = on_link(Quality::Automatic, 2_000.0);
    let first = planner.pick(FLAC, 0);
    assert_eq!(max(first), None);
    let round = planner.round();
    planner.measured(&steady(1_900.0));
    assert_eq!(planner.round(), round, "it still fits");
    planner.measured(&steady(200.0));
    assert_eq!(planner.round(), round + 1);
    planner.measured(&steady(200.0));
    assert_eq!(planner.round(), round + 1, "said once");
    assert_eq!(max(planner.pick(FLAC, 1_000)), Some(128));
}

#[test]
fn nothing_is_asked_for_again_when_nothing_smaller_exists() {
    let mut planner = on_link(Quality::Automatic, 30.0);
    assert_eq!(max(planner.pick(FLAC, 0)), Some(32));
    let round = planner.round();
    planner.measured(&steady(20.0));
    assert_eq!(planner.round(), round);
}

#[test]
fn a_device_that_slept_was_not_on_a_slow_link() {
    let mut planner = on_link(Quality::Automatic, 2_000.0);
    let pick = planner.pick(FLAC, 0);
    planner.engine(playing(pick.stream, 0, 1_000), 0);
    planner.engine(playing(pick.stream, 500, 3_000), 60 * MIN);
    planner.engine(playing(pick.stream, 1_000, 4_000), 60 * MIN + 1_000);
    assert_eq!(planner.link_kbps(), Some(2_000.0));
}

/// Audiobookshelf's and WebDAV's streams have no number of their own.
#[test]
fn every_song_without_a_number_has_the_next_one_got_ready() {
    let mut planner = on_link(Quality::Automatic, 5_000.0);
    for song in 0..3 {
        let due = plays_whole(&mut planner, 0, song * 240_000, 239);
        assert_eq!(due.len(), 1, "{due:?}");
    }
}
