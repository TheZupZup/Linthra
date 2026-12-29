//! The walk rule by rule, then whole walks over simulated connections: slow,
//! far away, dropping out, and at random.

use std::collections::BTreeMap;

use super::*;

const WAITS: [u32; 6] = [2_000, 5_000, 10_000, 15_000, 15_000, 15_000];

fn list(offset: u64, wait_ms: Option<u32>) -> Step {
    Step::ListPage {
        offset,
        size: 2,
        wait_ms,
    }
}

fn album(id: &str, wait_ms: Option<u32>) -> Step {
    Step::ReadAlbum {
        id: id.to_string(),
        wait_ms,
    }
}

const PING: Step = Step::Ping { wait_ms: None };

/// A walk of pages of two albums told to go one request at a time, so each
/// answer has one next step.
struct Turns(Walk);

impl Turns {
    fn new(max_pages: u32, batch_size: u64, retry_ms: &[u32]) -> Self {
        let mut turns = Turns(Walk::new(2, max_pages, batch_size, retry_ms.to_vec(), 2));
        assert_eq!(turns.next(), list(0, None));
        turns
    }

    /// Past `a, b` (one page of two, then an empty one), with `a` asked for.
    fn listed_ab(batch_size: u64, retry_ms: &[u32]) -> Self {
        let mut turns = Turns::new(10, batch_size, retry_ms);
        assert_eq!(turns.page(&["a", "b"], 2), list(2, None));
        assert_eq!(turns.page(&[], 0), album("a", None));
        turns
    }

    fn next(&mut self) -> Step {
        self.0.next(true, 0)
    }

    fn page(&mut self, ids: &[&str], entries: u64) -> Step {
        let ids = ids.iter().map(|s| s.to_string()).collect();
        self.0.page_read(ids, entries, 10);
        self.next()
    }

    fn read(&mut self, id: &str, songs: u64) -> Step {
        self.0.album_read(id, songs, 10);
        self.next()
    }

    fn failed(&mut self, album: &str, kind: ErrorKind) -> Step {
        self.0.failed((!album.is_empty()).then_some(album), kind);
        self.next()
    }

    fn pinged(&mut self) -> Step {
        self.0.pinged();
        self.next()
    }

    fn delivered(&mut self, keep_going: bool) -> Step {
        self.0.batch_delivered(keep_going);
        self.next()
    }
}

fn done(step: Step) -> Summary {
    match step {
        Step::Done(summary) => summary,
        other => panic!("{other:?}"),
    }
}

use ErrorKind::{NotReachable, NotSubsonic, ServerError, StreamUnavailable, Unauthorized};

#[test]
fn a_server_that_never_answered_is_given_up_on_soon() {
    let mut walk = Turns::new(10, 100, &WAITS);
    assert_eq!(walk.failed("", NotReachable), list(0, Some(2_000)));
    assert_eq!(walk.failed("", ServerError), list(0, Some(5_000)));
    assert_eq!(walk.failed("", NotReachable), Step::Fail { album: None });
}

#[test]
fn one_that_did_gets_every_wait() {
    let mut walk = Turns::new(10, 100, &WAITS);
    assert_eq!(walk.page(&["a", "b"], 2), list(2, None));
    for wait in WAITS {
        assert_eq!(walk.failed("", NotReachable), list(2, Some(wait)));
    }
    assert_eq!(walk.failed("", NotReachable), Step::Fail { album: None });
}

#[test]
fn credentials_end_the_walk_at_once() {
    let mut walk = Turns::listed_ab(100, &WAITS);
    let a = Step::Fail {
        album: Some("a".into()),
    };
    assert_eq!(walk.failed("a", Unauthorized), a);
}

#[test]
fn a_failure_that_ends_the_walk_isnt_replaced_by_a_later_one() {
    let mut walk = Turns::new(10, 100, &WAITS).0;
    walk.page_read(vec!["a".into(), "b".into()], 2, 10);
    walk.next(false, 0);
    walk.page_read(vec!["c".into(), "d".into()], 2, 10);
    walk.next(false, 0);
    walk.page_read(vec![], 0, 10);
    let mut out = Vec::new();
    while out.len() < 2 {
        match walk.next(false, 0) {
            Step::ReadAlbum { id, .. } => out.push(id),
            Step::Wait => walk.album_read(&out.remove(0), 0, 10),
            other => panic!("{other:?}"),
        }
    }
    walk.failed(Some(&out[0]), Unauthorized);
    walk.failed(Some(&out[1]), ErrorKind::InsecureConnection);
    let id = out.remove(0);
    assert_eq!(walk.next(false, 0), Step::Fail { album: Some(id) });
}

#[test]
fn an_album_that_keeps_failing_is_put_to_the_server_twice() {
    let mut walk = Turns::listed_ab(100, &[1]);
    assert_eq!(walk.failed("a", ServerError), album("a", Some(1)));
    assert_eq!(walk.failed("a", ServerError), PING);
    // The server answers, so the album gets one more try.
    assert_eq!(walk.pinged(), album("a", None));
    assert_eq!(walk.failed("a", ServerError), PING);
    // It is the problem, and the walk goes on.
    assert_eq!(walk.pinged(), album("b", None));
    assert_eq!(walk.read("b", 0), list(0, None));
    assert_eq!(walk.page(&["a", "b"], 2), list(2, None));
    let s = done(walk.page(&[], 0));
    assert_eq!(s.failed_album_count, 1);
    assert!(!s.is_complete() && !s.worth_resuming());
}

/// A page the network puts in front of the server, while it is down.
#[test]
fn an_album_isnt_blamed_for_a_server_that_was_away() {
    let mut walk = Turns::listed_ab(100, &[1, 2, 3]);
    assert_eq!(walk.failed("a", NotSubsonic), PING);
    assert_eq!(
        walk.failed("", NotReachable),
        Step::Ping { wait_ms: Some(1) }
    );
    assert_eq!(walk.pinged(), album("a", None));
    assert_eq!(walk.read("a", 1), album("b", None));
}

#[test]
fn a_server_that_comes_and_goes_ends_up_failing_the_album() {
    let mut walk = Turns::listed_ab(100, &[1]);
    assert_eq!(walk.failed("a", NotSubsonic), PING);
    for _ in 1..MOST_PINGS {
        walk.failed("", NotReachable);
        assert_eq!(walk.pinged(), album("a", None));
        assert_eq!(walk.failed("a", NotReachable), PING);
    }
    walk.failed("", NotReachable);
    assert_eq!(walk.pinged(), album("b", None));
}

#[test]
fn a_server_that_stops_answering_ends_the_walk_with_the_album_failure() {
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.failed("a", NotSubsonic), PING);
    assert_eq!(
        walk.failed("", NotReachable),
        Step::Fail {
            album: Some("a".into())
        }
    );
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.failed("a", NotSubsonic), PING);
    assert_eq!(walk.failed("", Unauthorized), Step::Fail { album: None });
}

#[test]
fn what_was_read_is_handed_over_before_the_walk_fails() {
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.read("a", 3), album("b", None));
    assert_eq!(walk.failed("b", Unauthorized), Step::DeliverBatch);
    assert_eq!(
        walk.delivered(true),
        Step::Fail {
            album: Some("b".into())
        }
    );
}

#[test]
fn after_three_failed_albums_the_rest_get_one_attempt() {
    let mut walk = Turns::new(10, 100, &[1]);
    assert_eq!(walk.page(&["a", "b"], 2), list(2, None));
    assert_eq!(walk.page(&["c", "d"], 2), list(4, None));
    assert_eq!(walk.page(&[], 0), album("a", None));
    for (failing, next) in [("a", "b"), ("b", "c"), ("c", "d")] {
        assert_eq!(walk.failed(failing, ServerError), album(failing, Some(1)));
        assert_eq!(walk.failed(failing, ServerError), PING);
        assert_eq!(walk.pinged(), album(failing, None));
        assert_eq!(walk.failed(failing, ServerError), PING);
        assert_eq!(walk.pinged(), album(next, None));
    }
    assert_eq!(walk.failed("d", ServerError), PING);
    assert_eq!(walk.pinged(), list(0, None));
}

#[test]
fn the_second_listing_finds_an_album_the_first_missed() {
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.read("a", 1), album("b", None));
    assert_eq!(walk.failed("b", StreamUnavailable), list(0, None));
    assert_eq!(walk.page(&["a", "c"], 2), list(2, None));
    assert_eq!(walk.page(&[], 0), album("c", None));
    assert_eq!(walk.read("c", 2), Step::DeliverBatch);
    let s = done(walk.delivered(true));
    assert_eq!(
        (s.album_count, s.missing_album_count, s.track_count),
        (3, 1, 3)
    );
    assert!(!s.is_complete(), "one album in three missing");
    assert!(s.worth_resuming());
}

#[test]
fn a_truncated_list_is_not_read_again() {
    let mut walk = Turns::new(1, 100, &[]);
    assert_eq!(walk.page(&["a", "b"], 2), album("a", None));
    assert_eq!(walk.read("a", 0), album("b", None));
    let s = done(walk.read("b", 0));
    assert!(s.truncated && !s.worth_resuming());
}

#[test]
fn a_second_listing_cut_off_by_the_cap_is_not_confirmed() {
    let mut walk = Turns::new(1, 100, &[]);
    // One album: the first reading ends short of the cap.
    assert_eq!(walk.page(&["a"], 1), album("a", None));
    assert_eq!(walk.read("a", 0), list(0, None));
    // A second album appeared: the page is full, and it is the last one.
    assert_eq!(walk.page(&["a", "b"], 2), album("b", None));
    let s = done(walk.read("b", 0));
    assert!(!s.truncated && !s.listing_confirmed);
    assert_eq!(s.album_count, 2);
}

#[test]
fn an_album_listed_twice_is_read_once() {
    let mut walk = Turns::new(10, 100, &[]);
    assert_eq!(walk.page(&["a", "b"], 2), list(2, None));
    assert_eq!(walk.page(&["b"], 1), album("a", None));
    assert_eq!(walk.read("a", 0), album("b", None));
    assert_eq!(walk.read("b", 0), list(0, None));
}

#[test]
fn the_sync_can_stop_the_walk() {
    let mut walk = Turns::listed_ab(2, &[]);
    assert_eq!(walk.read("a", 3), Step::DeliverBatch);
    let s = done(walk.delivered(false));
    assert!(s.stopped && s.track_count == 0);

    // Between two requests too, with nothing more handed over.
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.read("a", 3), album("b", None));
    walk.0.stop();
    assert!(done(walk.next()).stopped);
}

#[test]
fn a_dropped_second_listing_keeps_what_was_read() {
    let mut walk = Turns::listed_ab(100, &[]);
    assert_eq!(walk.read("a", 1), album("b", None));
    assert_eq!(walk.read("b", 1), list(0, None));
    assert_eq!(walk.failed("", NotReachable), Step::DeliverBatch);
    let s = done(walk.delivered(true));
    assert!(!s.listing_confirmed && s.worth_resuming());
}

/// What a connection does to a request.
struct Link {
    /// How far away the server is.
    latency_ms: u64,
    bytes_per_second: u64,
    /// When it is down, from and until.
    down: Vec<(u64, u64)>,
}

impl Link {
    fn is_down(&self, now: u64) -> bool {
        self.down.iter().any(|&(a, b)| (a..b).contains(&now))
    }
}

/// Reads `a, b, c, d, a` with the answers coming in the order `came`, and says
/// how far each batch of songs reached.
fn reached_after(came: &[&str], fails: &str) -> Vec<Option<(u64, u64)>> {
    let mut walk = Walk::new(10, 10, 1, vec![], 0);
    walk.next(false, 0);
    let ids: Vec<String> = ["a", "b", "c", "d", "a"].map(String::from).to_vec();
    walk.page_read(ids, 5, 10);
    let mut reached = Vec::new();
    let mut waiting: Vec<&str> = came.to_vec();
    let mut out = Vec::new();
    loop {
        match walk.next(false, 0) {
            Step::ReadAlbum { id, .. } => out.push(id),
            Step::Wait => {
                let at = waiting.iter().position(|id| out.contains(&(*id).into()));
                let id = waiting.remove(at.unwrap());
                out.retain(|o| o != id);
                if id == fails {
                    walk.failed(Some(id), StreamUnavailable);
                } else {
                    walk.album_read(id, 10, 10);
                }
            }
            Step::DeliverBatch => {
                reached.push(walk.reached());
                walk.batch_delivered(true);
            }
            Step::ListPage { .. } => return reached,
            other => panic!("{other:?}"),
        }
    }
}

#[test]
fn a_batch_says_how_far_the_listing_is_read_without_a_gap() {
    let at = |albums, songs| Some((albums, songs));
    assert_eq!(
        reached_after(&["a", "b", "c", "d"], ""),
        [at(1, 10), at(2, 20), at(3, 30), at(5, 40)]
    );
    // Albums come back in any order: the ones past a gap don't count yet.
    assert_eq!(
        reached_after(&["b", "a", "d", "c"], ""),
        [at(1, 10), at(2, 20), at(2, 20), at(5, 40)]
    );
    // One that left the server is no gap.
    assert_eq!(
        reached_after(&["b", "a", "c", "d"], "a"),
        [at(2, 10), at(3, 20), at(5, 30)]
    );
}

#[test]
fn a_walk_goes_on_from_where_another_was_cut_off() {
    let mut walk = Turns(Walk::new(2, 10, 1, vec![], 2).after(2));
    assert_eq!(walk.next(), list(0, None));
    walk.page(&["a", "b"], 2);
    walk.page(&["c", "d"], 2);
    assert_eq!(walk.page(&[], 0), album("c", None));
    assert_eq!(walk.read("c", 5), Step::DeliverBatch);
    assert_eq!(walk.0.reached(), Some((3, 5)));
    assert_eq!(walk.delivered(true), album("d", None));
    // The second listing doesn't bring back the first two either.
    assert_eq!(walk.read("d", 0), list(0, None));
    walk.page(&["a", "b"], 2);
    walk.page(&["c", "d"], 2);
    let s = done(walk.page(&[], 0));
    assert!(s.is_complete());
    assert_eq!((s.album_count, s.track_count), (4, 5));
}

struct Sent {
    step: Step,
    /// Waits before it goes out, then for its answer to start.
    wait_ms: u64,
    latency_ms: u64,
    bytes: u64,
    sent_at: u64,
}

/// A walk of `albums` albums of 12 songs, seen from Dart.
#[derive(Default)]
struct Trip {
    ended: Option<Step>,
    took_ms: u64,
    /// When each batch came, and its songs.
    batches: Vec<(u64, u64)>,
    reads: BTreeMap<String, u32>,
    most_out: usize,
    requests: usize,
}

const ALBUM_BYTES: u64 = 13_000;
const LISTED_BYTES: u64 = 600;
const TICK_MS: u64 = 20;

/// Walks over `link`, whose bandwidth the requests that are out share. `alone`
/// says when a song streams.
fn walk_over(link: &Link, albums: u64, alone: impl Fn(u64) -> bool) -> Trip {
    let mut walk = Walk::new(500, 200, 2_000, WAITS.to_vec(), 2);
    let mut trip = Trip::default();
    let mut out: Vec<Sent> = Vec::new();
    let (mut now, mut songs) = (0u64, 0u64);
    loop {
        assert!(now < 24 * 3_600_000, "never ends");
        loop {
            let step = walk.next(alone(now), now);
            let (bytes, wait) = match &step {
                Step::Wait => break,
                Step::DeliverBatch => {
                    trip.batches.push((now, std::mem::take(&mut songs)));
                    walk.batch_delivered(true);
                    continue;
                }
                Step::ListPage {
                    offset,
                    size,
                    wait_ms,
                } => (
                    albums.saturating_sub(*offset).min(u64::from(*size)) * LISTED_BYTES,
                    *wait_ms,
                ),
                Step::ReadAlbum { id, wait_ms } => {
                    *trip.reads.entry(id.clone()).or_default() += 1;
                    (ALBUM_BYTES, *wait_ms)
                }
                Step::Ping { wait_ms } => (200, *wait_ms),
                _ => {
                    trip.ended = Some(step);
                    trip.took_ms = now;
                    return trip;
                }
            };
            trip.requests += 1;
            let wait_ms = u64::from(wait.unwrap_or(0));
            out.push(Sent {
                step,
                wait_ms,
                latency_ms: link.latency_ms,
                bytes,
                sent_at: now + wait_ms,
            });
            trip.most_out = trip.most_out.max(out.len());
        }
        assert!(!out.is_empty(), "waits for nothing");
        now += TICK_MS;
        let down = link.is_down(now);
        let busy = out.iter().filter(|s| s.wait_ms + s.latency_ms == 0).count() as u64;
        let share = link.bytes_per_second * TICK_MS / 1_000 / busy.max(1);
        let mut i = 0;
        while i < out.len() {
            let sent = &mut out[i];
            if sent.wait_ms > 0 {
                sent.wait_ms = sent.wait_ms.saturating_sub(TICK_MS);
                i += 1;
                continue;
            }
            let took = now - sent.sent_at;
            let lost = down || took >= 20_000;
            if !lost && sent.latency_ms > 0 {
                sent.latency_ms = sent.latency_ms.saturating_sub(TICK_MS);
                i += 1;
                continue;
            }
            sent.bytes = sent.bytes.saturating_sub(share);
            if !lost && sent.bytes > 0 {
                i += 1;
                continue;
            }
            let took = took as u32;
            match out.remove(i).step {
                Step::ReadAlbum { id, .. } if lost => walk.failed(Some(&id), NotReachable),
                _ if lost => walk.failed(None, NotReachable),
                Step::ReadAlbum { id, .. } => {
                    songs += 12;
                    walk.album_read(&id, 12, took);
                }
                Step::ListPage { offset, size, .. } => {
                    let end = albums.min(offset + u64::from(size));
                    let ids: Vec<String> = (offset..end).map(|n| format!("al-{n}")).collect();
                    let entries = ids.len() as u64;
                    walk.page_read(ids, entries, took);
                }
                _ => walk.pinged(),
            }
        }
    }
}

/// The walk ended with everything read once, and every song handed over.
fn whole(trip: &Trip, albums: u64) {
    let Some(Step::Done(summary)) = &trip.ended else {
        panic!("{:?}", trip.ended)
    };
    assert!(summary.is_complete(), "{summary:?}");
    assert_eq!(trip.reads.len() as u64, albums);
    assert_eq!(trip.batches.iter().map(|b| b.1).sum::<u64>(), albums * 12);
    assert_eq!(summary.track_count, albums * 12);
}

fn minutes(n: u64) -> u64 {
    n * 60_000
}

#[test]
fn a_good_connection_is_used() {
    let link = Link {
        latency_ms: 20,
        bytes_per_second: 10_000_000,
        down: vec![],
    };
    let trip = walk_over(&link, 2_000, |_| false);
    whole(&trip, 2_000);
    // One at a time: 80 s.
    assert!(trip.took_ms < 20_000, "{}", trip.took_ms);
}

/// 25 KB/s, and 64 kbps.
#[test]
fn a_slow_connection_reads_everything_and_shows_songs_on_the_way() {
    for bytes_per_second in [25_000, 8_000] {
        let link = Link {
            latency_ms: 300,
            bytes_per_second,
            down: vec![],
        };
        let trip = walk_over(&link, 300, |_| false);
        whole(&trip, 300);
        assert!(trip.reads.values().all(|n| *n == 1), "nothing timed out");
        assert!(trip.batches[0].0 < 60_000, "{:?}", trip.batches[0]);
        for pair in trip.batches.windows(2) {
            assert!(pair[1].0 - pair[0].0 < 50_000, "{pair:?}");
        }
    }
}

/// A second there and back, on a connection with room.
#[test]
fn a_far_away_server_is_asked_for_several_albums_at_once() {
    let link = Link {
        latency_ms: 1_000,
        bytes_per_second: 1_000_000,
        down: vec![],
    };
    let trip = walk_over(&link, 600, |_| false);
    whole(&trip, 600);
    assert_eq!(trip.most_out, 6);
    // One at a time: over 10 minutes.
    assert!(trip.took_ms < minutes(3), "{}", trip.took_ms);
}

#[test]
fn while_a_song_streams_one_request_is_out_at_a_time() {
    let link = Link {
        latency_ms: 100,
        bytes_per_second: 1_000_000,
        down: vec![],
    };
    let trip = walk_over(&link, 200, |_| true);
    whole(&trip, 200);
    assert_eq!(trip.most_out, 1);
}

/// Several requests are lost together each time, and none of their albums
/// may be taken for broken.
#[test]
fn a_connection_that_drops_for_a_minute_loses_nothing() {
    for (from, until) in [(10_000, 13_000), (10_000, 40_000), (30_000, 90_000)] {
        let link = Link {
            latency_ms: 200,
            bytes_per_second: 100_000,
            down: vec![(from, until), (until + 20_000, until + 28_000)],
        };
        let trip = walk_over(&link, 1_000, |_| false);
        whole(&trip, 1_000);
    }
}

#[test]
fn a_connection_that_stays_down_ends_the_walk_in_a_few_minutes() {
    let link = Link {
        latency_ms: 50,
        bytes_per_second: 1_000_000,
        down: vec![(15_000, u64::MAX)],
    };
    let trip = walk_over(&link, 10_000, |_| false);
    assert!(matches!(trip.ended, Some(Step::Fail { album: Some(_) })));
    assert!(trip.took_ms < minutes(3), "{}", trip.took_ms);
    let lost: u32 = trip.reads.values().map(|n| n - 1).sum();
    assert!(lost <= 12, "{lost} asked again");
    // What came before the drop was handed over.
    assert!(trip.batches.iter().map(|b| b.1).sum::<u64>() > 0);
}

#[test]
fn whole_walks_over_random_connections() {
    let mut seed = 0x9E37_79B9_7F4A_7C15u64;
    let mut below = |n: u64| {
        seed ^= seed >> 12;
        seed ^= seed << 25;
        seed ^= seed >> 27;
        (seed.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) % n
    };
    let mut finished = 0;
    for run in 0..150 {
        let mut at = 5_000;
        let mut down = Vec::new();
        for _ in 0..below(5) {
            at += below(60_000);
            let until = at + below(100_000);
            down.push((at, until));
            at = until;
        }
        let link = Link {
            latency_ms: below(2_000),
            bytes_per_second: 8_000 + below(400_000),
            down,
        };
        let albums = below(250);
        let streams = below(60_000);
        let trip = walk_over(&link, albums, |now| (now / 30_000 + streams) % 3 == 0);
        // Whatever happened, no song is handed over twice or made up.
        let handed: u64 = trip.batches.iter().map(|b| b.1).sum();
        assert!(handed <= albums * 12, "run {run}");
        assert!(trip.most_out <= 6);
        if let Some(Step::Done(summary)) = &trip.ended {
            finished += 1;
            assert_eq!(summary.track_count, handed, "run {run}");
            if summary.is_complete() {
                assert_eq!(handed, albums * 12, "run {run}");
            }
        }
    }
    assert!(finished > 100, "{finished}");
}
