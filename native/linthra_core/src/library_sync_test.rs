//! What a sync does step by step, what each failure means for each server,
//! and which requests wait, are covered or run again.

use crate::library_sync::*;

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
            let answer = if step.act == Act::Fetch {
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
                Act::Fetch => fetched.clone(),
                Act::ReadSignature => Answer { text: None, ..ok() },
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
        up_to_date: false,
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
fn a_navidrome_sync_saves_as_it_reads_then_prunes() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.begin(Some("ada"), Why::Asked);
    assert!(step.begins);
    assert_eq!(step.card, Some(Card::Reading { saved: 0 }));
    let (acts, card) = rig.acts(step, &count(12));
    assert_eq!(
        acts,
        [
            Act::Adopt,
            Act::MarkPending,
            Act::Fetch,
            Act::Prune,
            Act::ShowLibrary,
            Act::ClearPending,
            Act::LoadExtras,
            Act::RecordAccount("ada".into()),
        ]
    );
    assert_eq!(card, Some(synced(12)));
    assert!(!rig.desk.syncing());
}

#[test]
fn a_jellyfin_sync_replaces_the_library_in_one_go() {
    let mut rig = Rig::new(Provider::Jellyfin);
    let step = rig.begin(Some("ada"), Why::Asked);
    let fetched = Answer {
        skipped: 3,
        ..count(12)
    };
    let (acts, card) = rig.acts(step, &fetched);
    assert_eq!(
        acts,
        [
            Act::Adopt,
            Act::Fetch,
            Act::Replace,
            Act::ShowLibrary,
            Act::LoadExtras,
            Act::RecordAccount("ada".into()),
        ]
    );
    let Some(Card::Synced {
        tracks, skipped, ..
    }) = card
    else {
        panic!("{card:?}");
    };
    assert_eq!((tracks, skipped), (12, 3));
}

#[test]
fn a_plex_sync_writes_in_batches_and_remembers_what_it_saw() {
    let mut rig = Rig::new(Provider::Plex);
    let step = rig.ask();
    assert_eq!(step.act, Act::ReadSignature);
    let fetched = Answer {
        count: 12,
        ..text("abc")
    };
    let (acts, card) = rig.acts(step, &fetched);
    assert_eq!(
        acts,
        [
            Act::ReadSignature,
            Act::Fetch,
            Act::SaveAll,
            Act::Prune,
            Act::ShowLibrary,
            Act::SaveSignature("abc".into()),
        ]
    );
    assert_eq!(card, Some(synced(12)));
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
        let writes = |act: &Act| matches!(act, Act::Prune | Act::Replace);
        assert_eq!(acts.iter().any(writes), prunes, "{provider:?}");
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
        assert_eq!(!acts.contains(&Act::ClearPending), stays_on_record);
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
fn an_unchanged_plex_library_is_left_as_it_is() {
    let mut rig = Rig::new(Provider::Plex);
    let library = Answer {
        count: 12,
        ..text("abc")
    };
    let up_to_date = |step: &Step| {
        matches!(
            step.card,
            Some(Card::Synced {
                up_to_date: true,
                tracks: 12,
                ..
            })
        )
    };

    // Saved by the last run of the app.
    rig.ask();
    let step = rig.answer(text("abc"));
    assert_eq!(step.act, Act::Fetch);
    assert_eq!(rig.answer(library.clone()).act, Act::Count);
    let step = rig.answer(count(12));
    assert_eq!(step.act, Act::Over);
    assert!(up_to_date(&step));

    // The next one doesn't read it again.
    assert_eq!(rig.ask().act, Act::Fetch);
    assert_eq!(rig.answer(library.clone()).act, Act::Count);
    // Songs went from the library since, so it is written again.
    let step = rig.answer(count(11));
    assert_eq!(step.act, Act::SaveAll);
    assert_eq!(step.card, Some(Card::Saving { tracks: 12 }));
    rig.on_to(step, &Act::Over, &ok());

    // And when they can't be counted, whatever the count says.
    rig.ask();
    rig.answer(library.clone());
    let uncounted = Answer {
        count: 12,
        ..failed(Fault::Device)
    };
    assert_eq!(rig.answer(uncounted).act, Act::SaveAll);
    let step = rig.answer(ok());
    rig.on_to(step, &Act::Over, &ok());

    // Another library is written without a count.
    rig.ask();
    let other = Answer {
        count: 12,
        ..text("abd")
    };
    assert_eq!(rig.answer(other).act, Act::SaveAll);
}

#[test]
fn removing_the_plex_songs_forgets_what_the_library_was_made_of() {
    let mut rig = Rig::new(Provider::Plex);
    let library = Answer {
        count: 12,
        ..text("abc")
    };
    let step = rig.ask();
    rig.on_to(step, &Act::Over, &library);
    rig.live = visit("ada", 1);
    assert_eq!(rig.ask().act, Act::Fetch);
    assert_eq!(rig.answer(library.clone()).act, Act::SaveAll);

    // Also before the first sync: the record on the device may be left over.
    let mut rig = Rig::new(Provider::Plex);
    rig.live = visit("ada", 1);
    assert_eq!(rig.ask().act, Act::Fetch);
    assert_eq!(rig.answer(library).act, Act::SaveAll);
}

#[test]
fn a_plex_sync_that_failed_isnt_remembered() {
    let library = Answer {
        count: 12,
        ..text("abc")
    };
    let mut rig = Rig::new(Provider::Plex);
    let step = rig.ask();
    rig.on_to(step, &Act::Prune, &library);
    rig.answer(failed(Fault::Device));
    rig.ask();
    assert_eq!(rig.answer(library).act, Act::SaveAll);
}

#[test]
fn each_batch_counts_and_the_first_one_shows() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.ask();
    rig.on_to(step, &Act::Fetch, &ok());
    let step = rig.batch(5);
    assert_eq!(step.act, Act::ShowLibrary);
    assert_eq!(step.card, Some(Card::Reading { saved: 5 }));
    let step = rig.batch(9);
    assert_eq!(step.act, Act::GoOn);
    assert_eq!(step.card, Some(Card::Reading { saved: 9 }));

    // Plex says how many there are in all from the start.
    let mut rig = Rig::new(Provider::Plex);
    let step = rig.ask();
    rig.on_to(step, &Act::SaveAll, &count(12));
    let step = rig.batch(5);
    assert_eq!((step.act, step.card), (Act::ShowLibrary, None));
}

#[test]
fn a_batch_after_the_sign_in_ended_stops_the_walk() {
    let mut rig = Rig::new(Provider::Subsonic);
    let step = rig.ask();
    rig.on_to(step, &Act::Fetch, &ok());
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
    let library = Answer {
        count: 12,
        ..text("abc")
    };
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
fn a_navidrome_or_webdav_failure_is_tried_again_when_that_can_help() {
    use Fault::*;
    for (provider, fault) in FAULTS
        .into_iter()
        .flat_map(|fault| [(Provider::Subsonic, fault), (Provider::Webdav, fault)])
    {
        let retried = matches!(fault, Unreachable | ServerError | Unexpected | Device);
        for saved in [0, 7] {
            let mut rig = Rig::new(provider);
            let step = rig.begin(Some("ada"), Why::Asked);
            rig.on_to(step, &Act::Fetch, &ok());
            if saved > 0 {
                rig.batch(saved);
            }
            let mut step = rig.answer(failed(fault));
            if !retried {
                // Off the record first: the card says it won't be retried.
                assert_eq!((step.act, step.card), (Act::ClearPending, None));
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
        rig.on_to(step, &Act::Fetch, &ok());
        let mut step = rig.answer(failed(fault));
        assert_eq!(step.act == Act::AskServer, check.is_some(), "{fault:?}");
        if let Some(check) = check {
            assert_eq!(step.card, None);
            step = rig.answer(check);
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

#[test]
fn a_plex_failure_is_final() {
    for fault in FAULTS {
        let mut rig = Rig::new(Provider::Plex);
        let step = rig.ask();
        rig.on_to(step, &Act::Fetch, &ok());
        let step = rig.answer(failed(fault));
        assert_eq!(step.act, Act::Over);
        assert!(matches!(
            step.card,
            Some(Card::Failed { retried: false, .. })
        ));
    }
}

/// A write that fails is a failure of the sync; a record that can't be saved
/// only costs work later.
#[test]
fn only_what_matters_fails_a_sync() {
    let library = Answer {
        count: 12,
        ..text("abc")
    };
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
                Act::Adopt | Act::Fetch | Act::SaveAll | Act::Replace | Act::Prune
            ) || act == Act::ShowLibrary;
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
    for provider in [Provider::Subsonic, Provider::Jellyfin] {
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
                up_to_date: false,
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
        let fetches = acts.iter().filter(|act| **act == Act::Fetch);
        assert_eq!(fetches.count(), 1, "{provider:?}");
    }
}

/// The run queued behind another account's belongs to whoever signed in, and
/// starts as soon as that one stops.
#[test]
fn another_accounts_sync_waits_and_then_runs() {
    for provider in [Provider::Subsonic, Provider::Jellyfin] {
        let mut rig = Rig::new(provider);
        let step = rig.begin(Some("ada"), Why::Asked);
        rig.on_to(step, &Act::Fetch, &ok());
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
    rig.on_to(step, &Act::Fetch, &ok());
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
    rig.on_to(step, &Act::Fetch, &ok());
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
    rig.on_to(step, &Act::Fetch, &ok());
    for _ in 0..3 {
        assert_eq!(rig.begin(None, Why::Changed).act, Act::Over);
    }
    rig.answer(count(12));
    rig.answer(ok());
    let step = rig.answer(ok());
    assert_eq!(step.act, Act::ShowLibrary);
    let step = rig.answer(ok());
    assert!(step.begins);
    assert_eq!(step.act, Act::Fetch);
    rig.acts(step, &count(3));
    assert!(!rig.desk.syncing());

    // Also behind one that failed, or whose server went away.
    for (next, answer) in [
        (live("ada"), failed(Fault::Unreachable)),
        (live("bob"), count(12)),
    ] {
        let mut rig = Rig::new(Provider::Plex);
        let step = rig.ask();
        rig.on_to(step, &Act::Fetch, &ok());
        rig.begin(None, Why::Changed);
        rig.live = next;
        assert!(rig.answer(answer).begins);
    }
}

/// Runs a resume up to the sync it starts.
fn resumed(rig: &mut Rig) -> Step {
    assert_eq!(rig.begin(None, Why::Back).act, Act::ReadPending);
    let step = rig.resume(text("ada"));
    assert_eq!((step.act, step.card), (Act::AskServer, None));
    assert_eq!(rig.resume(ok()).act, Act::ReadPending);
    assert_eq!(rig.resume(text("ada")).act, Act::Run("ada".into()));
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
        (None, text("ada"), Act::Over),
        // What another account left is dropped.
        (live("ada"), text("bob"), Act::ClearPending),
    ] {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.live = next;
        rig.begin(None, Why::Back);
        let step = rig.resume(answer);
        assert_eq!((step.act.clone(), step.card), (then, None));
        if step.act == Act::ClearPending {
            assert_eq!(rig.resume(ok()).act, Act::Over);
        }
        // And the next return to the app looks again.
        assert_eq!(rig.begin(None, Why::Back).act, Act::ReadPending);
    }
}

#[test]
fn a_server_that_is_off_isnt_synced_on_every_return_to_the_app() {
    for fault in FAULTS {
        let mut rig = Rig::new(Provider::Subsonic);
        rig.begin(None, Why::Back);
        rig.resume(text("ada"));
        let step = rig.resume(failed(fault));
        if matches!(fault, Fault::Unauthorized | Fault::Refused) {
            // Waiting won't fix it: the sync says so, and gives up.
            assert_eq!(step.act, Act::ReadPending);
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
        assert_eq!(rig.begin(None, Why::Back).act, Act::ReadPending);
    }
}

#[test]
fn a_sync_by_hand_never_waits_for_a_resume() {
    let mut rig = Rig::new(Provider::Subsonic);
    rig.begin(None, Why::Back);
    rig.resume(text("ada"));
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
        rig.resume(text("ada"));
        let step = rig.ask();
        rig.resume(ok());
        let mut on_record = text("ada");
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
        rig.resume(text("ada"));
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
    rig.on_to(step, &Act::Fetch, &ok());
    assert_eq!(rig.begin(None, Why::Back).act, Act::Over);
    let step = rig.answer(failed(Fault::Unreachable));
    assert!(matches!(step.card, Some(Card::Failed { .. })));
    assert_eq!(step.act, Act::Resume);
    // Once: the sync it starts doesn't ask for another.
    let step = resumed(&mut rig);
    rig.on_to(step, &Act::Fetch, &ok());
    assert_eq!(rig.answer(failed(Fault::Unreachable)).act, Act::Over);
    assert_eq!(rig.resume(ok()).act, Act::Over);

    // Coming back during the resume's own sync looks once more after it.
    let step = resumed(&mut rig);
    rig.on_to(step, &Act::Fetch, &ok());
    rig.begin(None, Why::Back);
    assert_eq!(rig.answer(failed(Fault::Unreachable)).act, Act::Over);
    assert_eq!(rig.resume(ok()).act, Act::ReadPending);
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
