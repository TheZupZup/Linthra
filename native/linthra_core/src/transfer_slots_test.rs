//! The transfer rules one at a time, then random runs of them.

use crate::transfer_slots::*;
use Purpose::{Download, PreCache};

const PLAYS: Playback = Playback {
    busy: false,
    wanted: true,
    streams: true,
    same_track: true,
};
const WAITS: Playback = Playback {
    busy: true,
    ..PLAYS
};
const NEXT_SONG: Playback = Playback {
    same_track: false,
    ..WAITS
};

fn enter(slots: &mut TransferSlots, purpose: Purpose, now: u64) -> (u32, bool) {
    let (id, answer) = slots.enter(purpose, now);
    (id, answer.go)
}

#[test]
fn a_few_run_at_once_in_the_order_they_came() {
    let mut slots = TransferSlots::new(2);
    let (a, a_goes) = enter(&mut slots, Download, 0);
    let (_, b_goes) = enter(&mut slots, Download, 0);
    let (c, c_goes) = enter(&mut slots, Download, 0);
    let (d, _) = enter(&mut slots, Download, 0);
    assert_eq!((a_goes, b_goes, c_goes), (true, true, false));
    assert_eq!(slots.leave(a, 0), [c]);
    assert_eq!(slots.leave(c, 0), [d]);
}

#[test]
fn a_download_goes_before_a_pre_cache_that_waited_longer() {
    let mut slots = TransferSlots::new(1);
    let (first, _) = enter(&mut slots, Download, 0);
    let (warm, _) = enter(&mut slots, PreCache, 0);
    let (asked, _) = enter(&mut slots, Download, 0);
    assert_eq!(slots.leave(first, 0), [asked]);
    assert_eq!(slots.leave(asked, 0), [warm]);
}

#[test]
fn a_pre_cache_under_way_gives_its_place_to_a_download() {
    let mut slots = TransferSlots::new(1);
    let (warm, _) = enter(&mut slots, PreCache, 0);
    let (asked, goes) = enter(&mut slots, Download, 0);
    assert!(!goes, "never two over a limit of one");
    let answer = slots.go_on(warm, 0);
    assert!(!answer.go);
    assert_eq!(answer.wake, [asked]);
    assert_eq!(slots.leave(asked, 0), [warm]);
}

#[test]
fn a_download_under_way_is_never_stopped_for_another() {
    let mut slots = TransferSlots::new(1);
    let (first, _) = enter(&mut slots, Download, 0);
    enter(&mut slots, Download, 0);
    assert!(slots.go_on(first, 0).go);
}

#[test]
fn a_sync_runs_beside_any_number_of_downloads() {
    let mut slots = TransferSlots::new(1);
    enter(&mut slots, Download, 0);
    enter(&mut slots, Download, 0);
    assert!(!slots.sync_alone());
    assert_eq!(slots.sync_rest(5_000, 0), Some(0));
}

#[test]
fn a_sync_stops_while_a_stream_waits_and_gives_it_half_a_slow_connection() {
    let mut slots = TransferSlots::new(3);
    slots.playback(WAITS, 0);
    assert_eq!(slots.sync_rest(10, 100), None);
    // It played soon: the connection is good until a request says otherwise.
    slots.playback(PLAYS, 500);
    assert!(slots.sync_alone());
    assert_eq!(slots.sync_rest(300, 600), Some(0));
    assert_eq!(slots.sync_rest(2_500, 600), Some(2_500));
    assert_eq!(slots.sync_rest(19_000, 600), Some(10_000));
    // It ran dry for long: slow, until it has played well for a while.
    slots.playback(WAITS, 1_000);
    slots.playback(PLAYS, 5_000);
    assert_eq!(slots.sync_rest(300, 9_000), Some(300));
    assert_eq!(slots.sync_rest(300, 125_000), Some(0));
    // Paused, or a song on this device: nothing to give way to.
    slots.playback(
        Playback {
            wanted: false,
            ..PLAYS
        },
        6_000,
    );
    assert!(!slots.sync_alone());
    assert_eq!(slots.sync_rest(2_500, 6_000), Some(0));
}

#[test]
fn a_song_that_was_slow_to_start_fills_its_buffer_before_a_sync_goes_on() {
    let mut slots = TransferSlots::new(3);
    slots.playback(WAITS, 0);
    slots.playback(PLAYS, 2_000);
    assert_eq!(slots.sync_rest(0, 2_000), Some(2_000));
    assert_eq!(slots.sync_rest(0, 3_500), Some(500));
    assert_eq!(slots.sync_rest(1_800, 3_500), Some(1_800));
    assert_eq!(slots.sync_rest(0, 4_000), Some(0));
    // However long it waited.
    slots.playback(WAITS, 10_000);
    slots.playback(PLAYS, 40_000);
    assert_eq!(slots.sync_rest(0, 40_000), Some(5_000));
    // Paused meanwhile: the connection is free.
    slots.playback(
        Playback {
            wanted: false,
            ..PLAYS
        },
        41_000,
    );
    assert_eq!(slots.sync_rest(0, 41_000), Some(0));
}

#[test]
fn covers_come_together_unless_a_song_streams_over_a_slow_link() {
    let mut slots = TransferSlots::new(3);
    assert_eq!(slots.covers(true, 0), Covers::Together, "nothing plays");
    slots.playback(PLAYS, 0);
    assert_eq!(slots.covers(false, 0), Covers::Together);
    assert_eq!(slots.covers(true, 0), Covers::Alone);
    // Another song starting on a good connection changes nothing for them.
    slots.playback(WAITS, 1_000);
    assert_eq!(slots.covers(false, 1_100), Covers::Alone);
    slots.playback(PLAYS, 1_500);
    assert_eq!(slots.covers(false, 1_500), Covers::Together);
    // It ran dry for long.
    slots.playback(WAITS, 2_000);
    slots.playback(PLAYS, 8_000);
    assert_eq!(slots.covers(false, 8_000), Covers::Alone);
    assert_eq!(slots.covers(false, 130_000), Covers::Together);
}

#[test]
fn covers_that_never_come_in_time_are_left_alone_for_a_while() {
    let mut slots = TransferSlots::new(3);
    slots.playback(PLAYS, 0);
    slots.cover_ended(false, 20_000);
    slots.cover_ended(true, 40_000);
    slots.cover_ended(false, 60_000);
    assert_eq!(slots.covers(true, 60_000), Covers::Alone, "not in a row");
    slots.cover_ended(false, 80_000);
    assert_eq!(slots.covers(true, 80_000), Covers::None);
    assert_eq!(
        slots.covers(false, 80_000),
        Covers::Together,
        "a better link"
    );
    assert_eq!(slots.covers(true, 140_000), Covers::Alone, "one more try");
    slots.cover_ended(false, 160_000);
    assert_eq!(slots.covers(true, 279_000), Covers::None, "twice as long");
    assert_eq!(slots.covers(true, 280_000), Covers::Alone);
    for _ in 0..50 {
        slots.cover_ended(false, 300_000);
    }
    assert_eq!(slots.covers(true, 779_000), Covers::None);
    assert_eq!(slots.covers(true, 780_000), Covers::Alone, "never longer");
    slots.cover_ended(true, 800_000);
    slots.cover_ended(false, 820_000);
    assert_eq!(slots.covers(true, 820_000), Covers::Alone);
}

#[test]
fn everything_stops_while_a_stream_waits_for_sound() {
    let mut slots = TransferSlots::new(2);
    let (a, _) = enter(&mut slots, Download, 0);
    let (b, _) = enter(&mut slots, PreCache, 0);
    slots.playback(WAITS, 0);
    assert!(!slots.go_on(a, 100).go);
    assert!(!slots.go_on(b, 100).go);
    assert!(!enter(&mut slots, Download, 100).1);
    // A short wait: all of them again, those under way first.
    assert_eq!(slots.playback(PLAYS, 500).len(), 2);
    assert!(slots.go_on(a, 500).go);
}

#[test]
fn only_a_stream_the_listener_waits_for_stops_them() {
    let mut slots = TransferSlots::new(1);
    let (a, _) = enter(&mut slots, Download, 0);
    let paused = Playback {
        wanted: false,
        ..WAITS
    };
    let offline = Playback {
        streams: false,
        ..WAITS
    };
    for playback in [PLAYS, paused, offline] {
        slots.playback(playback, 0);
        assert!(slots.go_on(a, 0).go, "{playback:?}");
    }
}

#[test]
fn a_long_wait_leaves_one_and_each_calm_minute_gives_one_back() {
    let mut slots = TransferSlots::new(3);
    let ids: Vec<u32> = (0..3).map(|_| enter(&mut slots, Download, 0).0).collect();
    slots.playback(WAITS, 0);
    for &id in &ids {
        assert!(!slots.go_on(id, 1_000).go);
    }
    assert_eq!(slots.playback(PLAYS, 4_000), [ids[0]]);
    assert!(slots.go_on(ids[0], 63_999).wake.is_empty());
    assert_eq!(slots.go_on(ids[0], 64_000).wake, [ids[1]]);
    // One that is parked asks by itself too, now and then.
    assert!(!slots.go_on(ids[2], 100_000).go);
    assert!(slots.go_on(ids[2], 124_000).go);
}

#[test]
fn short_waits_in_a_row_count_as_a_slow_connection() {
    let mut slots = TransferSlots::new(3);
    slots.playback(WAITS, 0);
    slots.playback(PLAYS, 500);
    assert_eq!(slots.limit(500), 3);
    slots.playback(WAITS, 10_000);
    slots.playback(PLAYS, 10_500);
    assert_eq!(slots.limit(10_500), 1);
}

#[test]
fn skipping_through_songs_does_not() {
    let mut slots = TransferSlots::new(3);
    for song in 0..5 {
        slots.playback(NEXT_SONG, song * 1_500);
    }
    slots.playback(PLAYS, 7_000);
    slots.playback(NEXT_SONG, 9_000);
    slots.playback(PLAYS, 9_500);
    assert_eq!(slots.limit(9_500), 3);
}

#[test]
fn a_slow_connection_is_all_theirs_once_nothing_streams() {
    let mut slots = TransferSlots::new(3);
    slots.playback(WAITS, 0);
    slots.playback(PLAYS, 5_000);
    assert_eq!(slots.limit(5_000), 1);
    let paused = Playback {
        wanted: false,
        ..PLAYS
    };
    slots.playback(paused, 6_000);
    assert_eq!(slots.limit(6_000), 3);
    slots.playback(PLAYS, 7_000);
    assert_eq!(slots.limit(7_000), 1);
}

/// xorshift64*: small, seeded, and the same on every machine.
struct Rng(u64);

impl Rng {
    fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % n
    }
}

/// Dart's side: who was told to go, and who waits to be.
#[derive(Default)]
struct Dart {
    going: Vec<(u32, Purpose)>,
    stopped: Vec<(u32, Purpose)>,
}

impl Dart {
    fn wake(&mut self, ids: Vec<u32>) {
        for id in ids {
            let at = self.stopped.iter().position(|t| t.0 == id);
            let at = at.expect("only one that waits is woken");
            self.going.push(self.stopped.swap_remove(at));
        }
    }
}

/// Transfers come, go on, and end in any order while playback starts, runs
/// dry, pauses and changes songs. There are never more going than places, a
/// place is never left empty while one waits, and all of them end.
#[test]
fn random_runs_strand_nobody_and_never_pass_the_limit() {
    for seed in 1..=20_000_u64 {
        let mut rng = Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let most = 1 + rng.below(4);
        let mut slots = TransferSlots::new(most as u32);
        let mut dart = Dart::default();
        let mut now = 0;
        for _ in 0..60 {
            now += [0, 40, 900, 5_000, 61_000][rng.below(5)];
            match rng.below(5) {
                0 => {
                    let purpose = [Download, PreCache][rng.below(2)];
                    let (id, answer) = slots.enter(purpose, now);
                    let list = if answer.go {
                        &mut dart.going
                    } else {
                        &mut dart.stopped
                    };
                    list.push((id, purpose));
                    dart.wake(answer.wake);
                }
                1 if !dart.going.is_empty() => {
                    let at = rng.below(dart.going.len());
                    let transfer = dart.going.swap_remove(at);
                    let answer = slots.go_on(transfer.0, now);
                    let list = if answer.go {
                        &mut dart.going
                    } else {
                        &mut dart.stopped
                    };
                    list.push(transfer);
                    dart.wake(answer.wake);
                }
                2 if !dart.going.is_empty() => {
                    let at = rng.below(dart.going.len());
                    let (id, _) = dart.going.swap_remove(at);
                    dart.wake(slots.leave(id, now));
                }
                _ => {
                    let playback = Playback {
                        busy: rng.below(2) == 0,
                        wanted: rng.below(4) != 0,
                        streams: rng.below(4) != 0,
                        same_track: rng.below(3) != 0,
                    };
                    dart.wake(slots.playback(playback, now));
                }
            }
            assert!(dart.going.len() <= most, "seed {seed}");
            assert_eq!(dart.going.len(), slots.going(), "seed {seed}");
            let limit = slots.limit(now);
            assert!(
                dart.stopped.is_empty() || dart.going.len() >= limit,
                "seed {seed}: a place is empty while one waits"
            );
        }
        // The song plays: every transfer gets its turn and ends.
        dart.wake(slots.playback(PLAYS, now));
        while let Some((id, _)) = dart.going.pop() {
            dart.wake(slots.leave(id, now));
        }
        assert!(dart.stopped.is_empty(), "seed {seed}: some never ran");
    }
}
