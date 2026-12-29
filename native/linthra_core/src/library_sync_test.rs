//! What a sync does step by step, what each failure means for each server,
//! and which requests wait, are covered or run again.

use crate::library_sync::*;
use crate::sync_record::{Mark, Part as ReadSoFar, Record, Whole};

fn live(account: &str) -> Option<Live> {
    visit(account, 0)
}

fn visit(account: &str, visit: i64) -> Option<Live> {
    Some(Live {
        account: account.into(),
        visit,
    })
}

fn ok() -> Answer {
    Answer::default()
}

fn failed(fault: Fault) -> Answer {
    Answer {
        fault: Some(fault),
        ..ok()
    }
}

fn text(text: &str) -> Answer {
    Answer {
        text: Some(text.into()),
        ..ok()
    }
}

/// The mark a server gives its library, and the songs it has when it can say
/// what changed.
fn mark(mark: &str, total: Option<i64>, changed: Option<i64>) -> Answer {
    Answer {
        total,
        changed,
        ..text(mark)
    }
}

/// A record of ada's.
fn record(pending: bool, whole: Option<(&str, i64)>, part: Option<(&str, &str, i64)>) -> Record {
    let mark = |text: &str, total| Mark {
        text: text.into(),
        total,
    };
    Record {
        account: "ada".into(),
        pending,
        whole: whole.map(|(text, count)| Whole {
            mark: mark(text, None),
            count,
            at_ms: 0,
        }),
        part: part.map(|(text, position, count)| ReadSoFar {
            mark: mark(text, None),
            position: position.into(),
            count,
        }),
    }
}

fn on_record(record: &Record) -> Answer {
    text(&record.write())
}

fn saves(record: &Record) -> Act {
    Act::SaveRecord(Some(record.write()))
}

const EVERYTHING: Act = Act::Fetch(Reading::All);

fn count(count: i64) -> Answer {
    Answer { count, ..ok() }
}

/// A desk, and who is signed in.
struct Rig {
    desk: Desk,
    live: Option<Live>,
}

impl Rig {
    fn new(provider: Provider) -> Self {
        Rig {
            desk: Desk::new(provider),
            live: live("ada"),
        }
    }

    fn ask(&mut self) -> Step {
        self.desk.begin(self.live.clone(), None, Why::Asked)
    }

    fn begin(&mut self, record: Option<&str>, why: Why) -> Step {
        let record = record.map(str::to_owned);
        self.desk.begin(self.live.clone(), record, why)
    }

    fn answer(&mut self, answer: Answer) -> Step {
        self.desk.answer(Lane::Main, self.live.clone(), answer)
    }

    fn batch(&mut self, saved: i64) -> Step {
        self.desk
            .answer(Lane::Batch, self.live.clone(), count(saved))
    }

    fn resume(&mut self, answer: Answer) -> Step {
        self.desk.answer(Lane::Resume, self.live.clone(), answer)
    }

    /// Goes on from `step` with everything going well until `until` comes up,
    /// and returns that step. `fetched` is what the fetch brings.
    fn on_to(&mut self, mut step: Step, until: &Act, fetched: &Answer) -> Step {
        for _ in 0..20 {
            if step.act == *until {
                return step;
            }
            let answer = if matches!(step.act, Act::Fetch(_)) {
                fetched.clone()
            } else {
                ok()
            };
            step = self.answer(answer);
        }
        panic!("never came to {until:?}");
    }

    /// Everything a sync does when all goes well, and the last card.
    fn acts(&mut self, mut step: Step, fetched: &Answer) -> (Vec<Act>, Option<Card>) {
        let (mut acts, mut card) = (Vec::new(), None);
        loop {
            card = step.card.or(card);
            if step.act == Act::Over {
                return (acts, card);
            }
            let answer = match step.act {
                Act::Fetch(_) => fetched.clone(),
                _ => ok(),
            };
            acts.push(step.act);
            step = self.answer(answer);
        }
    }
}

const PROVIDERS: [Provider; 4] = [
    Provider::Subsonic,
    Provider::Jellyfin,
    Provider::Plex,
    Provider::Webdav,
];

fn synced(tracks: i64) -> Card {
    Card::Synced {
        tracks,
        skipped: 0,
        unread_albums: 0,
        complete: true,
        playlists: Some(0),
        favorites: Some(0),
    }
}

#[test]
fn a_server_that_isnt_connected_is_asked_for_first() {
    for provider in PROVIDERS {
        let mut rig = Rig::new(provider);
        rig.live = None;
        let step = rig.ask();
        assert_eq!((step.card, step.act), (Some(Card::ConnectFirst), Act::Over));
        assert!(!rig.desk.syncing());
    }
}

#[test]
fn a_sync_saves_as_it_reads_then_prunes() {
    for provider in PROVIDERS {
        let mut rig = Rig::new(provider);
        let step = rig.begin(Some("ada"), Why::Asked);
        assert!(step.begins);
        assert_eq!(step.card, Some(Card::Reading { saved: 0 }));
        let fetched = Answer {
            skipped: 3,
            ..count(12)
        };
        let (acts, card) = rig.acts(step, &fetched);
        let mut expected = vec![
            Act::Adopt,
            Act::ReadRecord,
            Act::Look(None),
            saves(&record(true, None, None)),
            EVERYTHING,
            Act::Prune,
            Act::ShowLibrary,
            saves(&record(false, None, None)),
            Act::LoadExtras,
            Act::RecordAccount("ada".into()),
        ];
        if provider == Provider::Plex {
            // It has no account of its own.
            expected.remove(0);
            expected.truncate(7);
        }
        assert_eq!(acts, expected, "{provider:?}");
        let Some(Card::Synced {
            tracks, skipped, ..
        }) = card
        else {
            panic!("{card:?}");
        };
        assert_eq!((tracks, skipped), (12, 3));
        assert!(!rig.desk.syncing());
    }
}

/// A sync up to what it decides to read, from what is on `record` and what
/// the server says (`look`), with `held` songs in the library.
fn decides(provider: Provider, record: &Record, look: Answer, held: i64) -> (Rig, Step) {
    let mut rig = Rig::new(provider);
    let step = rig.ask();
    rig.on_to(step, &Act::ReadRecord, &ok());
    let mut step = rig.answer(on_record(record));
    assert!(matches!(step.act, Act::Look(_)));
    step = rig.answer(look);
    if step.act == Act::Count {
        step = rig.answer(count(held));
    }
    (rig, step)
}

fn reads(provider: Provider, record: &Record, look: Answer, held: i64) -> Option<Reading> {
    let (mut rig, step) = decides(provider, record, look, held);
    assert!(matches!(step.act, Act::SaveRecord(Some(_))));
    match rig.answer(ok()).act {
        Act::Fetch(reading) => Some(reading),
        _ => None,
    }
}

#[test]
fn a_library_that_didnt_change_isnt_read_again() {
    let left = record(false, Some(("scan 7", 12)), None);
    let (mut rig, step) = decides(Provider::Subsonic, &left, text("scan 7"), 12);
    // Its playlists and hearts can have changed all the same.
    let (acts, card) = rig.acts(step, &ok());
    assert_eq!(acts, [saves(&left), Act::LoadExtras]);
    assert_eq!(card, Some(synced(12)));

    for (look, held, now_ms) in [
        // Scanned since, or it doesn't say.
        (text("scan 8"), 12, 0),
        (ok(), 12, 0),
        // Songs went from the library here since.
        (text("scan 7"), 11, 0),
        // Read too long ago, or the clock was set back.
        (text("scan 7"), 12, 8 * 24 * 60 * 60 * 1000),
        (text("scan 7"), 12, -1),
    ] {
        let mut rig = Rig::new(Provider::Subsonic);
        let step = rig.ask();
        rig.on_to(step, &Act::ReadRecord, &ok());
        rig.answer(on_record(&left));
        rig.answer(look.clone());
        rig.answer(Answer {
            now_ms,
            ..count(held)
        });
        assert_eq!(rig.answer(ok()).act, EVERYTHING, "{look:?} {held} {now_ms}");
    }
}

#[test]
fn what_another_account_left_on_record_counts_for_nothing() {
    let mut left = record(true, Some(("scan 7", 12)), Some(("scan 7", "3", 5)));
    left.account = "bob".into();
    assert_eq!(
        reads(Provider::Subsonic, &left, text("scan 7"), 12),
        Some(Reading::All)
    );
}

/// Read up to song 40 of a library of 100, which had 98 before.
#[test]
fn a_reading_that_was_cut_off_goes_on_from_where_it_was() {
    let left = record(true, Some(("a", 98)), Some(("b", "0:40", 40)));
    for provider in PROVIDERS {
        let (mut rig, step) = decides(provider, &left, text("b"), 98);
        assert_eq!(step.act, saves(&left));
        assert_eq!(
            rig.answer(ok()).act,
            Act::Fetch(Reading::From("0:40".into()))
        );
        let step = rig.batch(30);
        assert_eq!(step.card, Some(Card::Reading { saved: 70 }));
        assert_eq!(rig.answer(count(60)).act, Act::Count);

        // The songs here are those that were read: none is gone.
        let step = rig.answer(count(100));
        assert_eq!(step.act, Act::ShowLibrary);
        let step = rig.answer(ok());
        // Plex never says what was edited, so the next sync reads it all.
        let whole = (provider != Provider::Plex).then_some(("b", 100));
        assert_eq!(step.act, saves(&record(false, whole, None)));
        assert_eq!(rig.acts(step, &ok()).1, Some(synced(100)));
    }

    // Some here weren't read, and nothing says which: everything is read
    // after all, and once.
    let (mut rig, _) = decides(Provider::Plex, &left, text("b"), 98);
    rig.answer(ok());
    rig.answer(count(60));
    let step = rig.answer(count(101));
    assert_eq!(step.act, saves(&record(true, Some(("a", 98)), None)));
    let step = rig.answer(ok());
    assert_eq!(step.act, EVERYTHING);
    let (acts, card) = rig.acts(step, &count(100));
    assert!(acts.contains(&Act::Prune));
    assert_eq!(card, Some(synced(100)));

    // The library changed, or what had been saved went.
    for (look, held) in [(text("c"), 98), (text("b"), 39), (ok(), 98)] {
        assert_eq!(reads(Provider::Plex, &left, look, held), Some(Reading::All));
    }
}

/// Jellyfin lists what changed since a time, and says how many songs it has.
#[test]
fn only_what_changed_is_read_where_the_server_can_say() {
    let mut left = record(false, Some(("9:00", 98)), None);
    // Two of its songs can't be read.
    left.whole.as_mut().unwrap().mark.total = Some(100);
    let changed = |total, held| {
        let look = mark("9:30", Some(total), None);
        let (mut rig, _) = decides(Provider::Jellyfin, &left, look, 98);
        assert_eq!(
            rig.answer(ok()).act,
            Act::Fetch(Reading::Since("9:00".into()))
        );
        // Not a place a whole reading could go on from.
        assert_eq!(rig.batch(3).record, None);
        assert_eq!(rig.answer(count(3)).act, Act::Count);
        let step = rig.answer(Answer {
            now_ms: 5_000,
            ..count(held)
        });
        (rig, step)
    };
    let (mut rig, step) = changed(101, 99);
    assert_eq!(step.act, Act::ShowLibrary);
    let mut then = left.clone();
    let whole = then.whole.as_mut().unwrap();
    whole.mark = Mark {
        text: "9:30".into(),
        total: Some(101),
    };
    // The rest was still last read when it was.
    (whole.count, whole.at_ms) = (99, 0);
    let step = rig.answer(Answer {
        now_ms: 5_000,
        ..ok()
    });
    assert_eq!(step.act, saves(&then));
    assert_eq!(rig.acts(step, &ok()).1, Some(synced(99)));

    // A song left the server: everything is read, to tell which.
    let (mut rig, step) = changed(100, 99);
    assert!(matches!(step.act, Act::SaveRecord(_)));
    assert_eq!(rig.answer(ok()).act, EVERYTHING);
}

#[test]
fn a_cut_off_reading_of_a_server_that_says_what_changed() {
    let mut left = record(true, None, Some(("9:00", "200", 200)));
    left.part.as_mut().unwrap().mark.total = Some(500);
    let what = |total, changed| {
        let look = mark("9:30", Some(total), changed);
        reads(Provider::Jellyfin, &left, look, 200)
    };
    assert_eq!(what(500, Some(0)), Some(Reading::From("200".into())));
    assert_eq!(what(500, Some(1)), Some(Reading::All));
    assert_eq!(what(501, Some(0)), Some(Reading::All));
    assert_eq!(what(500, None), Some(Reading::All));
}

/// A server that reads its files while it is synced sorts them anew, and some
/// songs come twice and others never.
#[test]
fn songs_that_moved_while_they_were_listed_are_read_again() {
    let read = |songs, moved| Answer {
        moved,
        total: Some(100.max(songs)),
        ..count(songs)
    };
    let begin = || {
        let mut rig = Rig::new(Provider::Jellyfin);
        let step = rig.ask();
        rig.on_to(step, &EVERYTHING, &ok());
        assert!(matches!(
            rig.answer(read(90, true)).act,
            Act::SaveRecord(Some(_))
        ));
        assert_eq!(rig.answer(ok()).act, EVERYTHING);
        rig
    };
    let (mut rig, step) = {
        let mut rig = begin();
        let step = rig.answer(read(100, false));
        (rig, step)
    };
    assert_eq!(step.act, Act::Prune);
    assert_eq!(rig.acts(step, &ok()).1, Some(synced(100)));

    // The same ones again: the server lists some of them twice.
    let same = Answer {
        total: Some(90),
        ..read(90, true)
    };
    assert_eq!(begin().answer(same).act, Act::Prune);

    // Others, so more may be missing: nothing goes, and it runs again later.
    assert_eq!(begin().answer(read(90, true)).act, Act::ShowLibrary);
    let mut rig = begin();
    let step = rig.answer(read(95, true));
    assert_eq!(step.act, Act::ShowLibrary);
    let Act::SaveRecord(Some(saved)) = rig.answer(ok()).act else {
        panic!("nothing on record");
    };
    let left = Record::read(&saved);
    assert!(left.pending && left.whole.is_none());
    // The card counts what both gave.
    let step = rig.answer(ok());
    assert!(
        matches!(
            rig.acts(step, &ok()).1,
            Some(Card::Synced { tracks: 100, .. })
        ),
        "the last reading alone"
    );

    // One that only read the rest starts over at once.
    let left = record(true, None, Some(("b", "40", 40)));
    let (mut rig, _) = decides(Provider::Plex, &left, text("b"), 40);
    rig.answer(ok());
    rig.answer(read(50, true));
    assert_eq!(rig.answer(ok()).act, EVERYTHING);
}

/// The number of songs then says nothing about what is missing here.
#[test]
fn a_library_that_changed_while_it_was_read_is_read_again() {
    for (total, trusted) in [(12, true), (11, false), (13, false)] {
        let mut rig = Rig::new(Provider::Jellyfin);
        let step = rig.ask();
        rig.on_to(step, &Act::Look(None), &ok());
        let step = rig.answer(mark("9:00", Some(total), None));
        rig.on_to(step, &Act::ShowLibrary, &count(12));
        let Act::SaveRecord(Some(text)) = rig.answer(ok()).act else {
            panic!("nothing on record");
        };
        assert_eq!(Record::read(&text).whole.is_some(), trusted, "{total}");
    }
}

/// An empty answer from a server whose whole library is synced is more likely
/// a broken server than an emptied one. Plex syncs the libraries picked, and
/// none picked is an empty library.
#[test]
fn an_empty_answer_takes_nothing_out_except_on_plex() {
    for (provider, prunes) in [
        (Provider::Subsonic, false),
        (Provider::Jellyfin, false),
        (Provider::Plex, true),
        (Provider::Webdav, false),
    ] {
        let mut rig = Rig::new(provider);
        let step = rig.ask();
        let (acts, card) = rig.acts(step, &count(0));
        assert_eq!(acts.contains(&Act::Prune), prunes, "{provider:?}");
        assert_eq!(card, Some(synced(0)));
        // The account can still have hearts and playlists.
        assert_eq!(acts.contains(&Act::LoadExtras), provider != Provider::Plex);
    }
}

#[test]
fn a_walk_that_may_have_missed_songs_prunes_nothing() {
    for (worth_resuming, stays_on_record) in [(true, true), (false, false)] {
        let mut rig = Rig::new(Provider::Subsonic);
        let step = rig.begin(Some("ada"), Why::Asked);
        let fetched = Answer {
            complete: false,
            unread_albums: 2,
            worth_resuming,
            ..count(12)
        };
        let (acts, card) = rig.acts(step, &fetched);
        assert!(!acts.contains(&Act::Prune));
        assert!(acts.contains(&Act::ShowLibrary));
        let last = acts.iter().rev().find_map(|act| match act {
            Act::SaveRecord(record) => record.clone(),
            _ => None,
        });
        let left = Record::read(&last.unwrap());
        assert_eq!((left.pending, left.whole), (stays_on_record, None));
        // It ran to its end: the account's first sync is behind it.
        assert!(acts.contains(&Act::RecordAccount("ada".into())));
        let Some(Card::Synced {
            complete,
            unread_albums,
            ..
        }) = card
        else {
            panic!("{card:?}");
        };
        assert_eq!((complete, unread_albums), (false, 2));
    }
}

#[test]
fn each_batch_counts_and_the_first_one_shows() {
    for provider in PROVIDERS {
        let mut rig = Rig::new(provider);
        let step = rig.ask();
        rig.on_to(step, &Act::Look(None), &ok());
        let step = rig.answer(text("b"));
        rig.on_to(step, &EVERYTHING, &ok());
        let batch = |position: &str, songs, up_to| Answer {
            count: songs,
            total: up_to,
            ..text(position)
        };
        let live = rig.live.clone();
        let step = rig
            .desk
            .answer(Lane::Batch, live.clone(), batch("4", 5, None));
        assert_eq!(step.act, Act::ShowLibrary);
        assert_eq!(step.card, Some(Card::Reading { saved: 5 }));
        let left = record(true, None, Some(("b", "4", 5)));
        assert_eq!(step.record, Some(left.write()));
        // One that isn't all read up to one place.
        let step = rig.desk.answer(Lane::Batch, live, batch("6", 9, Some(7)));
        assert_eq!(step.act, Act::GoOn);
        assert_eq!(step.card, Some(Card::Reading { saved: 9 }));
        let left = record(true, None, Some(("b", "6", 7)));
        assert_eq!(step.record, Some(left.write()));
    }
}

#[test]
fn a_batch_after_the_sign_in_ended_stops_the_walk() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.ask();
    rig.on_to(step, &EVERYTHING, &ok());
    for next in [None, live("bob"), visit("ada", 1)] {
        rig.live = next;
        let step = rig.batch(5);
        assert_eq!((step.act, step.card), (Act::Stop, None));
    }
}

/// Whatever step a sync is on, once its sign-in is over it does nothing more
/// and leaves the card to the next one.
#[test]
fn a_sync_stops_at_any_step_once_its_sign_in_is_over() {
    let library = count(12);
    for provider in PROVIDERS {
        let all = {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            rig.acts(step, &library).0
        };
        for act in &all {
            for next in [None, live("bob"), visit("ada", 1)] {
                for answer in [ok(), failed(Fault::Unreachable), failed(Fault::Device)] {
                    let mut rig = Rig::new(provider);
                    let step = rig.begin(Some("ada"), Why::Asked);
                    rig.on_to(step, act, &library);
                    rig.live = next.clone();
                    let step = rig.answer(answer);
                    assert_eq!(
                        (step.act, step.card),
                        (Act::Over, Some(Card::Idle)),
                        "{provider:?} at {act:?}"
                    );
                    assert!(!rig.desk.syncing());
                }
            }
        }
        // A write whose turn came too late, even when the account is back by
        // the time it says so.
        for act in all {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            rig.on_to(step, &act, &library);
            let step = rig.answer(Answer {
                left_out: true,
                ..ok()
            });
            assert_eq!((step.act, step.card), (Act::Over, Some(Card::Idle)));
        }
    }
}

const FAULTS: [Fault; 6] = [
    Fault::Unreachable,
    Fault::Unauthorized,
    Fault::ServerError,
    Fault::Unexpected,
    Fault::Refused,
    Fault::Device,
];

#[test]
fn a_failure_is_tried_again_when_that_can_help() {
    use Fault::*;
    for fault in FAULTS {
        let retried = matches!(fault, Unreachable | ServerError | Unexpected | Device);
        for (provider, saved) in [
            (Provider::Subsonic, 0),
            (Provider::Subsonic, 7),
            (Provider::Plex, 0),
            (Provider::Plex, 7),
            (Provider::Webdav, 0),
            (Provider::Webdav, 7),
        ] {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            rig.on_to(step, &EVERYTHING, &ok());
            if saved > 0 {
                rig.batch(saved);
            }
            let mut step = rig.answer(failed(fault));
            if !retried {
                // Off the record first: the card says it won't be retried.
                assert_eq!(step.card, None);
                assert_eq!(step.act, saves(&record(false, None, None)));
                step = rig.answer(ok());
            }
            let Some(Card::Failed {
                saved: kept,
                retried: says,
                ..
            }) = step.card
            else {
                panic!("{fault:?}: {:?}", step.card);
            };
            assert_eq!((kept, says), (saved, retried), "{fault:?}");
            if saved > 0 {
                assert_eq!(step.act, Act::ShowLibrary);
                step = rig.answer(failed(Device));
                assert_eq!(step.card, None);
            }
            // The first sync didn't go through, so it isn't recorded.
            assert_eq!(step.act, Act::Over);
        }
    }
}

/// A long listing that times out says "unreachable" of a server that is up.
#[test]
fn a_jellyfin_failure_is_checked_with_the_server() {
    let reason = |fault: Fault, check: Option<Answer>| {
        let mut rig = Rig::new(Provider::Jellyfin);
        let step = rig.ask();
        rig.on_to(step, &EVERYTHING, &ok());
        let mut step = rig.answer(failed(fault));
        assert_eq!(step.act == Act::AskServer, check.is_some(), "{fault:?}");
        if let Some(check) = check {
            assert_eq!(step.card, None);
            step = rig.answer(check);
        }
        if let Act::SaveRecord(_) = step.act {
            assert_eq!(step.card, None);
            step = rig.answer(ok());
        }
        assert_eq!(step.act, Act::Over);
        let Some(Card::Failed {
            reason, checked, ..
        }) = step.card
        else {
            panic!("{:?}", step.card);
        };
        (reason, checked.reachable, checked.signed_in)
    };
    use Fault::*;
    // The sign-in was refused: nothing more to ask.
    assert_eq!(
        reason(Unauthorized, None),
        (Reason::SignInRequired, Some(true), Some(false))
    );
    // Not the server.
    assert_eq!(reason(Device, None), (Reason::Generic, None, None));
    for fault in [Unreachable, ServerError, Unexpected, Refused] {
        assert_eq!(
            reason(fault, Some(ok())),
            (Reason::LibraryOnly, Some(true), Some(true))
        );
        assert_eq!(
            reason(fault, Some(failed(Unauthorized))),
            (Reason::SignInRequired, Some(true), Some(false))
        );
        assert_eq!(
            reason(fault, Some(failed(Unreachable))),
            (Reason::ServerUnreachable, Some(false), None)
        );
        // No clear answer: what the sync said stands.
        let said = match fault {
            Unreachable => Reason::ServerUnreachable,
            ServerError => Reason::RetryLater,
            _ => Reason::Generic,
        };
        for check in [ServerError, Unexpected, Refused, Device] {
            assert_eq!(
                reason(fault, Some(failed(check))),
                (said, None, None),
                "{fault:?} then {check:?}"
            );
        }
    }
}

/// A write that fails is a failure of the sync; a record that can't be saved
/// only costs work later.
#[test]
fn only_what_matters_fails_a_sync() {
    let library = count(12);
    for provider in PROVIDERS {
        let all = {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            rig.acts(step, &library).0
        };
        for act in all {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            let before = rig.on_to(step, &act, &library);
            let step = rig.answer(failed(Fault::Device));
            let matters = matches!(
                act,
                Act::Adopt | Act::Fetch(_) | Act::Prune | Act::ShowLibrary
            );
            let fails = matches!(step.card, Some(Card::Failed { .. }));
            assert_eq!(fails, matters, "{provider:?} at {act:?}");
            if !matters {
                let (_, card) = rig.acts(step, &library);
                let card = card.or(before.card);
                assert!(matches!(card, Some(Card::Synced { .. })), "{act:?}");
            }
        }
    }
}

#[test]
fn playlists_or_favourites_that_dont_load_are_said_so() {
    for provider in [Provider::Subsonic, Provider::Jellyfin, Provider::Webdav] {
        let mut rig = Rig::new(provider);
        let step = rig.ask();
        rig.on_to(step, &Act::LoadExtras, &count(12));
        let step = rig.answer(Answer {
            playlists: None,
            favorites: Some(4),
            ..ok()
        });
        assert_eq!(
            step.card,
            Some(Card::Synced {
                tracks: 12,
                skipped: 0,
                unread_albums: 0,
                complete: true,
                playlists: None,
                favorites: Some(4),
            })
        );
    }
}

#[test]
fn a_request_while_a_sync_runs_is_covered_by_it() {
    for provider in PROVIDERS {
        let mut rig = Rig::new(provider);
        let step = rig.ask();
        let again = rig.ask();
        assert_eq!(
            (again.act, again.card, again.begins),
            (Act::Over, None, false)
        );
        let (acts, card) = rig.acts(step, &count(12));
        assert_eq!(card, Some(synced(12)));
        // The library was read once, not again for the second request.
        let fetches = acts.iter().filter(|act| **act == EVERYTHING);
        assert_eq!(fetches.count(), 1, "{provider:?}");
    }
}

/// The run queued behind another account's belongs to whoever signed in, and
/// starts as soon as that one stops.
#[test]
fn another_accounts_sync_waits_and_then_runs() {
    for provider in [Provider::Subsonic, Provider::Jellyfin, Provider::Webdav] {
        let mut rig = Rig::new(provider);
        let step = rig.begin(Some("ada"), Why::Asked);
        rig.on_to(step, &EVERYTHING, &ok());
        rig.live = live("bob");
        assert_eq!(rig.begin(Some("bob"), Why::Asked).act, Act::Over);
        // The Sync button on top doesn't drop bob's first-sync record.
        assert_eq!(rig.ask().act, Act::Over);
        let step = rig.answer(count(12));
        assert!(step.begins);
        assert_eq!(step.act, Act::Adopt);
        // No idle card in between.
        assert_eq!(step.card, Some(Card::Reading { saved: 0 }));
        let (acts, _) = rig.acts(step, &count(3));
        assert_eq!(acts.last(), Some(&Act::RecordAccount("bob".into())));
        // Once.
        assert!(!rig.desk.syncing());
    }
}

/// The same account signed in again waits too: what the running sync saved
/// went with the sign-out.
#[test]
fn the_same_account_signed_in_again_syncs_again() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.ask();
    rig.on_to(step, &EVERYTHING, &ok());
    rig.live = visit("ada", 1);
    rig.begin(Some("ada"), Why::Asked);
    let step = rig.answer(count(12));
    assert!(step.begins);
    let (acts, _) = rig.acts(step, &count(12));
    assert_eq!(acts.last(), Some(&Act::RecordAccount("ada".into())));
}

/// A run queued for one account syncs whoever is signed in when it starts,
/// and only that account may count as synced.
#[test]
fn an_account_is_only_recorded_for_its_own_sync() {
    let mut rig = Rig::new(Provider::Jellyfin);
    let step = rig.ask();
    rig.on_to(step, &EVERYTHING, &ok());
    rig.live = live("bob");
    rig.begin(Some("bob"), Why::Asked);
    rig.live = live("eve");
    let step = rig.answer(count(12));
    assert!(step.begins);
    let (acts, card) = rig.acts(step, &count(3));
    assert_eq!(acts.last(), Some(&Act::LoadExtras));
    assert_eq!(card, Some(synced(3)));

    // A manual request by the third account takes the place of the second's.
    let mut rig = Rig::new(Provider::Jellyfin);
    rig.ask();
    rig.live = live("bob");
    rig.begin(Some("bob"), Why::Asked);
    rig.live = live("eve");
    rig.ask();
    rig.live = live("bob");
    let step = rig.answer(ok());
    let (acts, _) = rig.acts(step, &count(3));
    assert_eq!(acts.last(), Some(&Act::LoadExtras));
}

#[test]
fn picking_other_plex_libraries_during_a_sync_runs_it_once_more() {
    let mut rig = Rig::new(Provider::Plex);
    let step = rig.ask();
    rig.on_to(step, &EVERYTHING, &ok());
    for _ in 0..3 {
        assert_eq!(rig.begin(None, Why::Changed).act, Act::Over);
    }
    rig.answer(count(12));
    rig.answer(ok());
    let step = rig.answer(ok());
    assert!(matches!(step.act, Act::SaveRecord(_)));
    let step = rig.answer(ok());
    assert!(step.begins);
    assert_eq!(step.act, Act::ReadRecord);
    rig.acts(step, &count(3));
    assert!(!rig.desk.syncing());

    // Also behind one that failed, or whose server went away.
    for (next, answer) in [
        (live("ada"), failed(Fault::Unreachable)),
        (live("bob"), count(12)),
    ] {
        let mut rig = Rig::new(Provider::Plex);
        let step = rig.ask();
        rig.on_to(step, &EVERYTHING, &ok());
        rig.begin(None, Why::Changed);
        rig.live = next;
        assert!(rig.answer(answer).begins);
    }
}

/// The record of a sync that was cut off. Older versions only saved whose.
fn cut_off(account: &str) -> Answer {
    text(account)
}

/// Runs a resume up to the sync it starts.
fn resumed(rig: &mut Rig) -> Step {
    assert_eq!(rig.begin(None, Why::Back).act, Act::ReadRecord);
    let step = rig.resume(cut_off("ada"));
    assert_eq!((step.act, step.card), (Act::AskServer, None));
    assert_eq!(rig.resume(ok()).act, Act::ReadRecord);
    assert_eq!(rig.resume(cut_off("ada")).act, Act::Run("ada".into()));
    rig.begin(Some("ada"), Why::Resumed)
}

#[test]
fn a_sync_that_was_cut_off_runs_again() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = resumed(&mut rig);
    assert!(step.begins);
    let (acts, _) = rig.acts(step, &count(12));
    // A first sync still counts as the first once it went through.
    assert_eq!(acts.last(), Some(&Act::RecordAccount("ada".into())));
    assert_eq!(rig.resume(ok()).act, Act::Over);
}

#[test]
fn nothing_on_record_for_this_account_resumes_nothing() {
    for (next, answer, then) in [
        (live("ada"), Answer { text: None, ..ok() }, Act::Over),
        (live("ada"), failed(Fault::Device), Act::Over),
        // The last one ended.
        (
            live("ada"),
            on_record(&record(false, Some(("a", 12)), None)),
            Act::Over,
        ),
        (None, cut_off("ada"), Act::Over),
        // What another account left is dropped.
        (live("ada"), cut_off("bob"), Act::SaveRecord(None)),
    ] {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.live = next;
        rig.begin(None, Why::Back);
        let step = rig.resume(answer);
        assert_eq!((step.act.clone(), step.card), (then, None));
        if step.act == Act::SaveRecord(None) {
            assert_eq!(rig.resume(ok()).act, Act::Over);
        }
        // And the next return to the app looks again.
        assert_eq!(rig.begin(None, Why::Back).act, Act::ReadRecord);
    }
}

#[test]
fn a_server_that_is_off_isnt_synced_on_every_return_to_the_app() {
    for fault in FAULTS {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.begin(None, Why::Back);
        rig.resume(cut_off("ada"));
        let step = rig.resume(failed(fault));
        if matches!(fault, Fault::Unauthorized | Fault::Refused) {
            // Waiting won't fix it: the sync says so, and gives up.
            assert_eq!(step.act, Act::ReadRecord);
            continue;
        }
        assert_eq!(step.act, Act::Over);
        assert!(matches!(
            step.card,
            Some(Card::Failed {
                retried: true,
                saved: 0,
                ..
            })
        ));
        assert_eq!(rig.begin(None, Why::Back).act, Act::ReadRecord);
    }
}

#[test]
fn a_sync_by_hand_never_waits_for_a_resume() {
    let mut rig = Rig::new(Provider::Subsonic);
    rig.begin(None, Why::Back);
    rig.resume(cut_off("ada"));
    // The server is being asked when Sync is pressed.
    let step = rig.ask();
    assert!(step.begins);
    // It doesn't answer: that sync says so itself.
    let asked = rig.resume(failed(Fault::Unreachable));
    assert_eq!((asked.act, asked.card), (Act::Over, None));
    rig.on_to(step, &Act::Over, &count(12));

    // Or it does, and the sync is still running, or already done.
    for finishes in [false, true] {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.begin(None, Why::Back);
        rig.resume(cut_off("ada"));
        let step = rig.ask();
        rig.resume(ok());
        let mut on_record = cut_off("ada");
        if finishes {
            rig.on_to(step, &Act::Over, &count(12));
            on_record.text = None;
        }
        assert_eq!(rig.resume(on_record).act, Act::Over);
    }
}

#[test]
fn the_account_that_left_during_a_resume_isnt_synced() {
    for answer in [ok(), failed(Fault::Unreachable)] {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.begin(None, Why::Back);
        rig.resume(cut_off("ada"));
        rig.live = live("bob");
        let step = rig.resume(answer);
        assert_eq!((step.act, step.card), (Act::Over, None));
    }
}

/// Android brings the app back with the frozen sync's request still open.
#[test]
fn coming_back_during_a_sync_that_then_fails_tries_once_more() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.ask();
    rig.on_to(step, &EVERYTHING, &ok());
    assert_eq!(rig.begin(None, Why::Back).act, Act::Over);
    let step = rig.answer(failed(Fault::Unreachable));
    assert!(matches!(step.card, Some(Card::Failed { .. })));
    assert_eq!(step.act, Act::Resume);
    // Once: the sync it starts doesn't ask for another.
    let step = resumed(&mut rig);
    rig.on_to(step, &EVERYTHING, &ok());
    assert_eq!(rig.answer(failed(Fault::Unreachable)).act, Act::Over);
    assert_eq!(rig.resume(ok()).act, Act::Over);

    // Coming back during the resume's own sync looks once more after it.
    let step = resumed(&mut rig);
    rig.on_to(step, &EVERYTHING, &ok());
    rig.begin(None, Why::Back);
    assert_eq!(rig.answer(failed(Fault::Unreachable)).act, Act::Over);
    assert_eq!(rig.resume(ok()).act, Act::ReadRecord);
    let empty = Answer { text: None, ..ok() };
    assert_eq!(rig.resume(empty).act, Act::Over);
}

#[test]
fn an_answer_nobody_waits_for_does_nothing() {
    for provider in PROVIDERS {
        let mut rig = Rig::new(provider);
        assert_eq!(rig.answer(ok()).act, Act::Over);
        assert_eq!(rig.resume(ok()).act, Act::Over);
        assert_eq!(rig.batch(5).act, Act::Stop);
        // After a step Dart couldn't carry out, the next request starts anew.
        rig.ask();
        rig.begin(None, Why::Changed);
        rig.desk.abandon();
        assert!(!rig.desk.syncing());
        let step = rig.ask();
        assert!(step.begins);
        rig.acts(step, &count(1));
        assert!(!rig.desk.syncing());
    }
}
