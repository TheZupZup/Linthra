//! The library sync of a server: Subsonic, Jellyfin, Plex and WebDAV.
//!
//! Every decision of "Sync library" is taken here: whether a request starts a
//! sync, is covered by the one running or waits behind it, what comes after
//! each step, when a sync must stop, what a failure means, and what the
//! settings card shows. Dart (lib/features/settings/source/) carries out one
//! step at a time (a fetch, a write, a saved record) and says how it went.
//!
//! The rules that keep a library safe:
//!
//! - one sync at a time, and never for an account that is no longer the one
//!   signed in: each answer comes with who is signed in now ([`Live`]), and a
//!   sync whose sign-in is over stops there and leaves the card idle;
//! - another account's songs leave before anything is fetched
//!   ([`Act::Adopt`]);
//! - songs are saved as they are read, over what is there;
//! - songs the server no longer lists go only after a fetch that is proven to
//!   have seen the whole library, and with something in it;
//! - an account counts as synced only once its sync went through, so a first
//!   sync that failed runs again at the next sign-in.
//!
//! A sync reads as little as it can prove to be enough ([`Reading`]): nothing
//! when the server says nothing changed, what changed since, the rest of a
//! reading that was cut off, or everything. Whatever isn't everything is
//! checked against the number of songs then in the library, and when that
//! doesn't add up everything is read after all, once. So is a listing whose
//! songs moved about while it was read.

use crate::sync_record::{Mark, Part as ReadSoFar, Record, Whole};

/// Whose library a desk syncs.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Provider {
    Subsonic,
    Jellyfin,
    /// Only the libraries picked, and none of an account's own: no
    /// playlists or favourites, and another server's songs are cleared when
    /// it is connected.
    Plex,
    /// It has no mark to give, so it is always read whole. The scan
    /// (`webdav::scan`) knows on its own what changed, and where it was cut
    /// off.
    Webdav,
}

/// Who is signed in. `visit` tells two sign-ins to one account apart where
/// that matters: a sign-out takes songs out of the library, so a sync that
/// started before it can't go on as if they were still there.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Live {
    pub account: String,
    pub visit: i64,
}

/// Why a sync is asked for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Why {
    /// The Sync button, or a sign-in.
    Asked,
    /// What to sync changed (the Plex libraries picked).
    Changed,
    /// The app was started or came back: a sync that was cut off runs again,
    /// if there is one.
    Back,
    /// It does, for the account it was for.
    Resumed,
}

/// What an answer is about. A sync and a resume can be under way at once.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lane {
    Main,
    /// A batch of the sync was written, `count` songs so far, while the
    /// reading or writing goes on.
    Batch,
    /// Looking for a sync that was cut off, which asks the server first. A
    /// sync started by hand never waits for it.
    Resume,
}

/// What went wrong with a step.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fault {
    Unreachable,
    /// The sign-in was refused.
    Unauthorized,
    ServerError,
    /// The server failed in a way the client has no name for.
    Unexpected,
    /// The server answered, and asking again changes nothing (a wrong
    /// address, not the right kind of server).
    Refused,
    /// Not the server: saving on this device, most likely.
    Device,
}

impl Fault {
    /// Whether trying again later can get past it on its own. The others need
    /// the user to change something first.
    fn worth_retrying(self) -> bool {
        !matches!(self, Fault::Unauthorized | Fault::Refused)
    }
}

/// Why a sync failed, for the next step the card offers.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Reason {
    ServerUnreachable,
    SignInRequired,
    /// The server and the sign-in are fine, only the sync didn't finish.
    LibraryOnly,
    RetryLater,
    Generic,
}

/// What the server said about itself when a failed sync asked it. None where
/// it isn't known.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Checked {
    pub reachable: Option<bool>,
    pub signed_in: Option<bool>,
}

/// How a step went. Only what the step was about is looked at.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Answer {
    pub fault: Option<Fault>,
    /// A write whose turn came after its sign-in had ended, so it wasn't
    /// made; or a reading that stopped because it was told to.
    pub left_out: bool,
    /// The record that was read; the mark the server gives its library
    /// ([`Mark::text`]); or, with a batch, where a later reading could go on.
    pub text: Option<String>,
    /// The songs counted, written so far, or fetched, each once.
    pub count: i64,
    /// The songs the server has ([`Mark::total`]); with a batch, those up to
    /// where `text` says, when that isn't all of them; or, with a reading,
    /// those of every reading of this sync together.
    pub total: Option<i64>,
    /// How many songs changed since the mark it was asked about, when it can
    /// say.
    pub changed: Option<i64>,
    /// The device's clock.
    pub now_ms: i64,
    /// Entries too broken to read.
    pub skipped: i64,
    /// Albums that kept failing while the server answered.
    pub unread_albums: i64,
    /// Whether it is proven that nothing the server has was missed.
    pub complete: bool,
    /// Songs moved about in the listing while it was read, so some may never
    /// have come.
    pub moved: bool,
    /// Whether reading it all again soon could get further.
    pub worth_resuming: bool,
    pub playlists: Part,
    pub favorites: Part,
}

impl Default for Answer {
    fn default() -> Self {
        Answer {
            fault: None,
            left_out: false,
            text: None,
            count: 0,
            total: None,
            changed: None,
            now_ms: 0,
            skipped: 0,
            unread_albums: 0,
            complete: true,
            moved: false,
            worth_resuming: false,
            playlists: Some(0),
            favorites: Some(0),
        }
    }
}

/// How many of something came along, none when it couldn't be loaded.
pub type Part = Option<i64>;

/// What the settings card shows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Card {
    Idle,
    ConnectFirst,
    /// Reading from the server, with this many songs saved so far.
    Reading {
        saved: i64,
    },
    Synced {
        tracks: i64,
        skipped: i64,
        unread_albums: i64,
        complete: bool,
        playlists: Part,
        favorites: Part,
    },
    Failed {
        reason: Reason,
        /// The songs saved before it failed, which stay.
        saved: i64,
        /// It is tried again on its own.
        retried: bool,
        checked: Checked,
    },
}

/// What of the library to read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Reading {
    All,
    /// The rest, from a position a batch came with.
    From(String),
    /// What changed since the time a mark gave.
    Since(String),
}

/// What Dart does next.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Act {
    /// Nothing: this request is settled.
    Over,
    /// Make the library this account's: another account's songs go first.
    /// None of them would play, or worse, on a server that numbers its songs,
    /// this server's song with the same number would play under the old
    /// title.
    Adopt,
    /// Read what the last sync left on record.
    ReadRecord,
    /// Save this record, or none.
    SaveRecord(Option<String>),
    /// Ask the server for its library's mark, and how much changed since the
    /// time given.
    Look(Option<String>),
    Fetch(Reading),
    /// Count the provider's songs in the library.
    Count,
    /// Take out the songs the fetch didn't see.
    Prune,
    /// Show the library as it is now.
    ShowLibrary,
    /// Load the account's playlists and favourites.
    LoadExtras,
    /// Record that this account has had its first sync.
    RecordAccount(String),
    /// Ask the server whether it answers.
    AskServer,
    /// Start a sync for this account, for a resume.
    Run(String),
    /// Look for a sync that was cut off.
    Resume,
    /// After a batch: go on reading or writing.
    GoOn,
    /// After a batch: stop, the sign-in is over.
    Stop,
}

/// One step: what the card shows from now on, if that changes, then what to
/// do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Step {
    /// A sync starts here, for the account signed in now.
    pub begins: bool,
    /// After a batch: how far the reading has come, to save first.
    pub record: Option<String>,
    pub card: Option<Card>,
    pub act: Act,
}

impl Step {
    fn new(act: Act) -> Self {
        Step {
            begins: false,
            record: None,
            card: None,
            act,
        }
    }

    fn show(card: Card, act: Act) -> Self {
        Step {
            begins: false,
            record: None,
            card: Some(card),
            act,
        }
    }
}

/// Where the running sync stands: the step Dart is on.
#[derive(Debug, Clone, PartialEq, Eq)]
enum At {
    Adopting,
    ReadingRecord,
    Looking,
    /// Counting the songs here, to tell what is worth reading.
    Sizing,
    /// Putting on record that a reading begins.
    Marking(Reading),
    Fetching(Reading),
    /// Counting the songs here, to tell whether reading only some was enough.
    Checking(Reading),
    Pruning,
    Showing,
    Settling,
    LoadingExtras,
    Recording,
    /// A failure is being looked into: the server is asked.
    Asking(Fault),
    /// A failure nothing will retry: that goes on record before the card says
    /// so.
    GivingUp(Reason, Checked),
    /// A failure is on the card, and what was saved is being shown.
    Failed,
}

#[derive(Debug, Clone)]
struct Run {
    live: Live,
    /// The account to record as synced once this went through.
    record: Option<String>,
    why: Why,
    at: At,
    /// What is on record, and will be once this ends.
    left: Record,
    /// Whether this sync is on record as having begun.
    marked: bool,
    /// The server's mark when the reading began.
    mark: Option<Mark>,
    /// The songs an earlier sync had saved of the reading this one goes on
    /// with.
    before: i64,
    /// The songs written so far.
    saved: i64,
    /// Only the songs that changed were read, and that was enough.
    only_changes: bool,
    library_shown: bool,
    /// How many songs a reading of everything gave, when some may never have
    /// come.
    moved: Option<i64>,
    fetched: Answer,
}

impl Run {
    fn synced_card(&self) -> Card {
        let fetched = &self.fetched;
        Card::Synced {
            tracks: fetched.count,
            skipped: fetched.skipped,
            unread_albums: fetched.unread_albums,
            complete: fetched.complete,
            playlists: fetched.playlists,
            favorites: fetched.favorites,
        }
    }

    /// What to read, with `held` songs in the library. None for nothing.
    fn worth_reading(&self, held: i64, changed: Option<i64>, now_ms: i64) -> Option<Reading> {
        let Some(mark) = &self.mark else {
            return Some(Reading::All);
        };
        if let Some(part) = &self.left.part {
            let same = mark.total == part.mark.total
                && (mark.text == part.mark.text || changed == Some(0));
            if same && held >= part.count {
                return Some(Reading::From(part.position.clone()));
            }
        }
        match self.left.whole.as_ref().filter(|w| w.trusted(now_ms)) {
            Some(whole) if mark.total.is_some() && whole.mark.total.is_some() => {
                Some(Reading::Since(whole.mark.text.clone()))
            }
            Some(whole) if whole.mark == *mark && whole.count == held => None,
            _ => Some(Reading::All),
        }
    }

    /// Whether a reading of only some of the library left all of it here,
    /// with `held` songs in it now.
    fn adds_up(&self, reading: &Reading, held: i64) -> bool {
        match (reading, &self.left.whole, &self.mark) {
            (Reading::Since(_), Some(whole), Some(mark)) => {
                // A server can count songs that can't be read.
                let (Some(then), Some(now)) = (whole.mark.total, mark.total) else {
                    return false;
                };
                now - held == then - whole.count
            }
            (Reading::From(_), _, _) => held == self.before + self.fetched.count,
            _ => false,
        }
    }
}

/// Where the resume stands.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Resuming {
    /// Reading whether a sync is on record as cut off.
    Reading,
    /// Dropping the record another account left.
    Dropping,
    Asking(Live),
    /// The server answers: reading the record again, as a sync by hand may
    /// have gone through meanwhile.
    Confirming(Live),
    Running,
}

/// One provider's syncs.
#[derive(Debug)]
pub struct Desk {
    provider: Provider,
    run: Option<Run>,
    /// A sync waits behind the running one, for the account that signed in
    /// meanwhile, with the account to record for it.
    again: bool,
    again_record: Option<String>,
    resuming: Option<Resuming>,
    /// The app came back while a sync ran. If that sync then fails in a way
    /// worth retrying, it runs once more straight away.
    resume_wanted: bool,
}

impl Desk {
    pub fn new(provider: Provider) -> Self {
        Desk {
            provider,
            run: None,
            again: false,
            again_record: None,
            resuming: None,
            resume_wanted: false,
        }
    }

    /// Whether a sync is running.
    pub fn syncing(&self) -> bool {
        self.run.is_some()
    }

    /// A sync is asked for, for whoever is signed in. `record` is the account
    /// to remember as synced once it goes through.
    pub fn begin(&mut self, live: Option<Live>, record: Option<String>, why: Why) -> Step {
        if why == Why::Back {
            return self.resume();
        }
        if self.run.is_some() {
            self.queue(live, record, why);
            return Step::new(Act::Over);
        }
        self.start(live, record, why)
    }

    /// A request that comes while a sync runs is covered by that sync, unless
    /// it is about something else: another account (the running sync stops
    /// on its own), or the libraries picked having changed.
    fn queue(&mut self, live: Option<Live>, record: Option<String>, why: Why) {
        if self.provider == Provider::Plex {
            self.again |= why == Why::Changed;
            return;
        }
        let (Some(live), Some(run)) = (live, &self.run) else {
            return;
        };
        if live == run.live {
            return;
        }
        self.again = true;
        // The Sync button pressed while this account's first sync waits must
        // not drop its record, or the account would sync its whole library
        // again at its next sign-in.
        if record.is_some() || self.again_record.as_deref() != Some(&live.account) {
            self.again_record = record;
        }
    }

    fn start(&mut self, live: Option<Live>, record: Option<String>, why: Why) -> Step {
        self.again = false;
        self.resume_wanted = false;
        let Some(live) = live else {
            let step = self.end(None);
            return Step {
                card: Some(Card::ConnectFirst),
                ..step
            };
        };
        let (at, act) = match self.provider {
            Provider::Plex => (At::ReadingRecord, Act::ReadRecord),
            _ => (At::Adopting, Act::Adopt),
        };
        self.run = Some(Run {
            live,
            record,
            why,
            at,
            left: Record::default(),
            marked: false,
            mark: None,
            before: 0,
            saved: 0,
            only_changes: false,
            library_shown: false,
            moved: None,
            fetched: Answer::default(),
        });
        Step {
            begins: true,
            ..Step::show(Card::Reading { saved: 0 }, act)
        }
    }

    /// The running sync is over. The one waiting behind it starts, or the
    /// app coming back meanwhile is seen to.
    fn end(&mut self, live: Option<Live>) -> Step {
        let why = self.run.take().map(|run| run.why);
        if self.again {
            let record = self.again_record.take();
            return self.start(live, record, why.unwrap_or(Why::Asked));
        }
        if self.resume_wanted && why != Some(Why::Resumed) {
            return Step::new(Act::Resume);
        }
        Step::new(Act::Over)
    }

    /// Ends the sync with `card` on show, unless another starts and shows its
    /// own.
    fn end_with(&mut self, card: Card, live: Option<Live>) -> Step {
        let step = self.end(live);
        Step {
            card: step.card.or(Some(card)),
            ..step
        }
    }

    /// A batch was written, `count` songs so far. Says whether to go on,
    /// stop, or show the library first: the first batch is on screen at once.
    fn saved(&mut self, live: Option<Live>, batch: Answer) -> Step {
        let Some(run) = self.run.as_mut().filter(|r| live.as_ref() == Some(&r.live)) else {
            return Step::new(Act::Stop);
        };
        run.saved = run.before + batch.count;
        let first = !std::mem::replace(&mut run.library_shown, true);
        let act = if first { Act::ShowLibrary } else { Act::GoOn };
        let mut step = Step::show(Card::Reading { saved: run.saved }, act);
        let whole = !matches!(run.at, At::Fetching(Reading::Since(_)));
        if let (true, Some(mark), Some(position)) = (whole, &run.mark, batch.text) {
            run.left.part = Some(ReadSoFar {
                mark: mark.clone(),
                position,
                count: run.before + batch.total.unwrap_or(batch.count),
            });
            step.record = Some(run.left.write());
        }
        step
    }

    /// A step went as `answer` says, with `live` signed in now.
    pub fn answer(&mut self, lane: Lane, live: Option<Live>, answer: Answer) -> Step {
        match lane {
            Lane::Main => self.sync_answer(live, answer),
            Lane::Batch => self.saved(live, answer),
            Lane::Resume => self.resume_answer(live, answer),
        }
    }

    fn sync_answer(&mut self, live: Option<Live>, answer: Answer) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        if live.as_ref() != Some(&run.live) || answer.left_out {
            // Signed out, or another account since: whatever this was about
            // to say or write belongs to a sign-in that is over.
            return self.end_with(Card::Idle, live);
        }
        if let Some(fault) = answer.fault {
            if let Some(step) = self.failed(fault, live.clone()) {
                return step;
            }
        }
        self.next(live, answer)
    }

    fn to(&mut self, at: At, act: Act) -> Step {
        if let Some(run) = self.run.as_mut() {
            run.at = at;
        }
        Step::new(act)
    }

    fn next(&mut self, live: Option<Live>, answer: Answer) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        match run.at.clone() {
            At::Adopting => self.to(At::ReadingRecord, Act::ReadRecord),
            At::ReadingRecord => {
                let account = &run.live.account;
                run.left = answer
                    .text
                    .map(|text| Record::read(&text))
                    .filter(|left| left.account == *account)
                    .unwrap_or_else(|| Record {
                        account: account.clone(),
                        ..Record::default()
                    });
                let since = run.left.part.as_ref().map(|p| p.mark.text.clone());
                self.to(At::Looking, Act::Look(since))
            }
            At::Looking => {
                run.mark = answer.text.map(|text| Mark {
                    text,
                    total: answer.total,
                });
                run.fetched.changed = answer.changed;
                if run.left.part.is_none() && run.left.whole.is_none() {
                    return self.read(Reading::All);
                }
                self.to(At::Sizing, Act::Count)
            }
            At::Sizing => {
                // Not counted, nothing here can be relied on.
                let held = answer.fault.map_or(answer.count, |_| -1);
                let changed = run.fetched.changed;
                match run.worth_reading(held, changed, answer.now_ms) {
                    Some(reading) => self.read(reading),
                    None => {
                        run.fetched = Answer {
                            count: held,
                            ..Answer::default()
                        };
                        self.settle(None)
                    }
                }
            }
            At::Marking(reading) => self.to(At::Fetching(reading.clone()), Act::Fetch(reading)),
            At::Fetching(reading) => {
                run.fetched = Answer {
                    playlists: Some(0),
                    favorites: Some(0),
                    ..answer
                };
                self.fetched(reading)
            }
            At::Checking(reading) => {
                let held = answer.fault.map_or(answer.count, |_| -1);
                if !run.adds_up(&reading, held) {
                    return self.read(Reading::All);
                }
                run.fetched.count = held;
                run.only_changes = matches!(reading, Reading::Since(_));
                self.to(At::Showing, Act::ShowLibrary)
            }
            At::Pruning => self.to(At::Showing, Act::ShowLibrary),
            At::Showing => self.settle(Some(answer.now_ms)),
            At::Settling if self.provider != Provider::Plex => {
                self.to(At::LoadingExtras, Act::LoadExtras)
            }
            At::Settling => self.synced(live),
            At::LoadingExtras => {
                run.fetched.playlists = answer.playlists;
                run.fetched.favorites = answer.favorites;
                self.synced(live)
            }
            At::Asking(fault) => {
                // It answers, so only the sync itself failed.
                let checked = Checked {
                    reachable: Some(true),
                    signed_in: Some(true),
                };
                self.fail(fault, Reason::LibraryOnly, checked, live)
            }
            At::GivingUp(reason, checked) => self.failed_with(reason, checked, live),
            At::Recording | At::Failed => self.end(live),
        }
    }

    /// Starts reading, once that is on record: whatever cuts it off, it runs
    /// again.
    fn read(&mut self, reading: Reading) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        if let (Reading::From(_), Some(part)) = (&reading, &run.left.part) {
            run.before = part.count;
        } else {
            run.before = 0;
            run.left.part = None;
        }
        run.marked = true;
        run.left.pending = true;
        let record = run.left.write();
        self.to(At::Marking(reading), Act::SaveRecord(Some(record)))
    }

    fn fetched(&mut self, reading: Reading) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        let fetched = &mut run.fetched;
        if !fetched.complete {
            fetched.count += run.before;
            return self.to(At::Showing, Act::ShowLibrary);
        }
        if reading != Reading::All {
            if fetched.moved {
                return self.read(Reading::All);
            }
            return self.to(At::Checking(reading), Act::Count);
        }
        // Read again, those that never came turn up. If it gives the very same
        // ones, the server just lists some twice.
        let count = fetched.count;
        let same = count > 0 && run.moved == Some(count) && fetched.total == Some(count);
        if fetched.moved && !same {
            if run.moved.is_none() {
                run.moved = Some(fetched.count);
                return self.read(Reading::All);
            }
            // It is still at it: later, then, and until then nothing goes.
            fetched.count = fetched.total.unwrap_or(count);
            fetched.complete = false;
            fetched.worth_resuming = true;
            return self.to(At::Showing, Act::ShowLibrary);
        }
        // An empty library never takes the songs already here out: a server
        // that suddenly lists nothing is more likely broken than emptied. On
        // Plex no library may be picked, or an empty one.
        if fetched.count == 0 && self.provider != Provider::Plex {
            return self.settle(None);
        }
        self.to(At::Pruning, Act::Prune)
    }

    /// The songs are in, and what the next sync needs to know goes on record.
    /// `read_at` is when a reading ended, none when the library was left as
    /// it was. A sync that missed albums because the server was changing
    /// stays on record, to run again; one that would only fail the same way
    /// doesn't.
    fn settle(&mut self, read_at: Option<i64>) -> Step {
        // Plex says nothing of a song that was edited, so its library is read
        // every time.
        let tells_all = self.provider != Provider::Plex;
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        run.left.pending = run.fetched.worth_resuming;
        run.left.part = None;
        if let Some(now_ms) = read_at {
            let fetched = &run.fetched;
            let mark = run.mark.clone().filter(|mark| {
                // A library that changed while it was read has another number
                // of songs than its mark says: comparing the two later would
                // prove nothing.
                let told = run.only_changes
                    || mark
                        .total
                        .is_none_or(|total| total == fetched.count + fetched.skipped);
                tells_all && fetched.complete && !fetched.moved && told
            });
            // Reading only what changed doesn't renew the trust in the rest.
            let since = run.left.whole.as_ref().filter(|_| run.only_changes);
            let at_ms = since.map_or(now_ms, |whole| whole.at_ms);
            run.left.whole = mark.map(|mark| Whole {
                mark,
                count: run.fetched.count,
                at_ms,
            });
        }
        let record = run.left.write();
        self.to(At::Settling, Act::SaveRecord(Some(record)))
    }

    fn synced(&mut self, live: Option<Live>) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        let card = run.synced_card();
        // A sync that waited behind another account's syncs whoever is signed
        // in when it starts, which may not be who it was asked for.
        let record = run.record.take().filter(|r| *r == run.live.account);
        match record.filter(|_| self.provider != Provider::Plex) {
            Some(account) => {
                run.at = At::Recording;
                Step::show(card, Act::RecordAccount(account))
            }
            None => self.end_with(card, live),
        }
    }

    /// A step failed. None when the sync goes on regardless.
    fn failed(&mut self, fault: Fault, live: Option<Live>) -> Option<Step> {
        let run = self.run.as_mut()?;
        match run.at.clone() {
            // Records that only save work later, a count, and a mark: without
            // an answer everything is read again.
            At::ReadingRecord
            | At::Looking
            | At::Sizing
            | At::Marking(_)
            | At::Checking(_)
            | At::Settling
            | At::LoadingExtras
            | At::Recording
            | At::GivingUp(..)
            | At::Failed => return None,
            At::Asking(first) => {
                let (reason, reachable, signed_in) = match fault {
                    Fault::Unauthorized => (Reason::SignInRequired, Some(true), Some(false)),
                    Fault::Unreachable => (Reason::ServerUnreachable, Some(false), None),
                    _ => (static_reason(first), None, None),
                };
                let checked = Checked {
                    reachable,
                    signed_in,
                };
                return Some(self.fail(first, reason, checked, live));
            }
            _ => {}
        }
        Some(match self.provider {
            Provider::Jellyfin if fault == Fault::Unauthorized => {
                let checked = Checked {
                    reachable: Some(true),
                    signed_in: Some(false),
                };
                self.fail(fault, Reason::SignInRequired, checked, live)
            }
            // A long listing that times out says "unreachable" of a server
            // that is up, so it is asked before the card says so.
            Provider::Jellyfin if fault != Fault::Device => {
                self.to(At::Asking(fault), Act::AskServer)
            }
            _ => self.fail(fault, static_reason(fault), Checked::default(), live),
        })
    }

    /// The sync failed. One that waiting won't fix comes off the record as
    /// cut off first, keeping how far it had come.
    fn fail(&mut self, fault: Fault, reason: Reason, checked: Checked, live: Option<Live>) -> Step {
        if let Some(run) = self.run.as_mut().filter(|r| r.marked) {
            if !fault.worth_retrying() || reason == Reason::SignInRequired {
                run.marked = false;
                run.left.pending = false;
                let record = run.left.write();
                let at = At::GivingUp(reason, checked);
                return self.to(at, Act::SaveRecord(Some(record)));
            }
        }
        self.failed_with(reason, checked, live)
    }

    fn failed_with(&mut self, reason: Reason, checked: Checked, live: Option<Live>) -> Step {
        let (saved, retried) = self
            .run
            .as_ref()
            .map_or((0, false), |r| (r.saved, r.marked));
        let card = Card::Failed {
            reason,
            saved,
            retried,
            checked,
        };
        if saved > 0 {
            // What was saved stays, and shows.
            let step = self.to(At::Failed, Act::ShowLibrary);
            return Step {
                card: Some(card),
                ..step
            };
        }
        self.end_with(card, live)
    }

    /// The app was started or came back: a sync that was cut off runs again,
    /// if one is on record for the account signed in. The server is asked
    /// first, and only then does the card show a sync. On a desktop every
    /// return to the window comes here, so with the server off the card would
    /// otherwise spin for as long as the app is used.
    fn resume(&mut self) -> Step {
        if self.run.is_some() || self.resuming.is_some() {
            self.resume_wanted = true;
            return Step::new(Act::Over);
        }
        self.look_again()
    }

    fn look_again(&mut self) -> Step {
        self.resume_wanted = false;
        self.resuming = Some(Resuming::Reading);
        Step::new(Act::ReadRecord)
    }

    fn resumed(&mut self) -> Step {
        self.resuming = None;
        Step::new(Act::Over)
    }

    fn resumed_or_again(&mut self) -> Step {
        if self.resume_wanted {
            self.look_again()
        } else {
            self.resumed()
        }
    }

    fn resume_answer(&mut self, live: Option<Live>, answer: Answer) -> Step {
        let Some(at) = self.resuming.clone() else {
            return Step::new(Act::Over);
        };
        match at {
            Resuming::Reading | Resuming::Confirming(_) => {
                let left = answer.text.map(|text| Record::read(&text));
                let (Some(live), Some(left)) = (live, left.filter(|l| l.pending)) else {
                    return self.resumed();
                };
                if left.account != live.account {
                    self.resuming = Some(Resuming::Dropping);
                    return Step::new(Act::SaveRecord(None));
                }
                if let Resuming::Confirming(asked) = at {
                    // A sync started by hand meanwhile covers this.
                    if self.run.is_some() || asked.account != live.account {
                        return self.resumed();
                    }
                    self.resuming = Some(Resuming::Running);
                    // Its account comes along, so a first sync that was cut
                    // off still counts as the first once it went through.
                    return Step::new(Act::Run(live.account));
                }
                self.resuming = Some(Resuming::Asking(live));
                Step::new(Act::AskServer)
            }
            Resuming::Dropping => self.resumed(),
            Resuming::Asking(asked) => {
                let same = live.as_ref().is_some_and(|l| l.account == asked.account);
                if !same {
                    return self.resumed_or_again();
                }
                match answer.fault {
                    // One that waiting won't fix counts as an answer: the
                    // sync then says so, and stops being resumed.
                    Some(fault) if fault.worth_retrying() => {
                        let card = (self.run.is_none()).then_some(Card::Failed {
                            reason: static_reason(fault),
                            saved: 0,
                            retried: true,
                            checked: Checked::default(),
                        });
                        let step = self.resumed_or_again();
                        Step { card, ..step }
                    }
                    _ => {
                        self.resuming = Some(Resuming::Confirming(asked));
                        Step::new(Act::ReadRecord)
                    }
                }
            }
            Resuming::Running => self.resumed_or_again(),
        }
    }

    /// Forgets the sync and the resume under way, after Dart couldn't carry
    /// out a step at all.
    pub fn abandon(&mut self) {
        self.run = None;
        self.again = false;
        self.again_record = None;
        self.resuming = None;
        self.resume_wanted = false;
    }
}

/// What a failure means on its own, without the server having been asked.
fn static_reason(fault: Fault) -> Reason {
    match fault {
        Fault::Unreachable => Reason::ServerUnreachable,
        Fault::Unauthorized => Reason::SignInRequired,
        Fault::ServerError => Reason::RetryLater,
        Fault::Unexpected | Fault::Refused | Fault::Device => Reason::Generic,
    }
}
