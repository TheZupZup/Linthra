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
//! - songs the server no longer lists go only after a fetch that is proven to
//!   have seen the whole library, and with something in it;
//! - an account counts as synced only once its sync went through, so a first
//!   sync that failed runs again at the next sign-in.

/// Whose library a desk syncs.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Provider {
    /// Written batch by batch as the walk reads it, and resumed when it was
    /// cut off.
    Subsonic,
    /// Fetched whole, then replaced whole.
    Jellyfin,
    /// Fetched whole for the libraries picked, then written in batches,
    /// unless nothing changed since the last sync.
    Plex,
    /// As Subsonic: written batch by batch as the scan finds the songs, and
    /// gone on with when it was cut off.
    Webdav,
}

impl Provider {
    /// Whether songs are written while the server is still being read. Such a
    /// sync is on record until it is through, to run again if it is cut off.
    pub fn writes_as_it_reads(self) -> bool {
        matches!(self, Provider::Subsonic | Provider::Webdav)
    }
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
    /// The record that was read; for a fetch, what the library is made of, to
    /// tell whether it changed (Plex).
    pub text: Option<String>,
    /// The songs counted, written so far, or fetched, each once.
    pub count: i64,
    /// Entries too broken to read.
    pub skipped: i64,
    /// Albums that kept failing while the server answered.
    pub unread_albums: i64,
    /// Whether it is proven that nothing the server has was missed.
    pub complete: bool,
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
            skipped: 0,
            unread_albums: 0,
            complete: true,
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
    /// Writing this many songs.
    Saving {
        tracks: i64,
    },
    Synced {
        tracks: i64,
        skipped: i64,
        unread_albums: i64,
        complete: bool,
        playlists: Part,
        favorites: Part,
        /// Nothing had changed, so nothing was written.
        up_to_date: bool,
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
    /// Record that a sync for this account has begun.
    MarkPending,
    /// Forget that record.
    ClearPending,
    /// Read that record.
    ReadPending,
    /// Read what the library was made of at the last sync.
    ReadSignature,
    SaveSignature(String),
    Fetch,
    /// Count the provider's songs in the library.
    Count,
    /// Write what was fetched, in batches, over what is there.
    SaveAll,
    /// Put what was fetched in place of what is there.
    Replace,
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
    pub card: Option<Card>,
    pub act: Act,
}

impl Step {
    fn new(act: Act) -> Self {
        Step {
            begins: false,
            card: None,
            act,
        }
    }

    fn show(card: Card, act: Act) -> Self {
        Step {
            begins: false,
            card: Some(card),
            act,
        }
    }
}

/// Where the running sync stands: the step Dart is on.
#[derive(Debug, Clone, PartialEq, Eq)]
enum At {
    Adopting,
    Marking,
    ReadingSignature,
    Fetching,
    Counting,
    Saving,
    Replacing,
    Pruning,
    Showing,
    Settling,
    LoadingExtras,
    SavingSignature,
    Recording,
    /// A failure is being looked into: the server is asked.
    Asking(Fault),
    /// A failure nothing will retry: its record goes before the card says so.
    GivingUp(Fault),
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
    /// The songs written so far by a sync that writes as it reads.
    saved: i64,
    library_shown: bool,
    fetched: Answer,
}

impl Run {
    fn synced_card(&self, up_to_date: bool) -> Card {
        let fetched = &self.fetched;
        Card::Synced {
            tracks: fetched.count,
            skipped: fetched.skipped,
            unread_albums: fetched.unread_albums,
            complete: fetched.complete,
            playlists: fetched.playlists,
            favorites: fetched.favorites,
            up_to_date,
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
    /// What the Plex library was made of at the last sync, whether that was
    /// read from the device yet, and the visit it belongs to: removing the
    /// synced songs starts another, and what it says is then wrong.
    signature: Option<String>,
    signature_read: bool,
    signature_visit: i64,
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
            signature: None,
            signature_read: false,
            signature_visit: 0,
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
        let mut run = Run {
            live,
            record,
            why,
            at: At::Adopting,
            saved: 0,
            library_shown: false,
            fetched: Answer::default(),
        };
        let reading = Card::Reading { saved: 0 };
        let step = if self.provider != Provider::Plex {
            Step::show(reading, Act::Adopt)
        } else {
            if run.live.visit != self.signature_visit {
                self.signature = None;
                self.signature_read = true;
                self.signature_visit = run.live.visit;
            }
            if self.signature_read {
                run.at = At::Fetching;
                Step::show(reading, Act::Fetch)
            } else {
                self.signature_read = true;
                run.at = At::ReadingSignature;
                Step::new(Act::ReadSignature)
            }
        };
        self.run = Some(run);
        Step {
            begins: true,
            ..step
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

    /// A batch was written, `saved` songs so far. Says whether to go on,
    /// stop, or show the library first: the first batch is on screen at once.
    fn saved(&mut self, live: Option<Live>, saved: i64) -> Step {
        let Some(run) = self.run.as_mut().filter(|r| live.as_ref() == Some(&r.live)) else {
            return Step::new(Act::Stop);
        };
        let first = !std::mem::replace(&mut run.library_shown, true);
        let act = if first { Act::ShowLibrary } else { Act::GoOn };
        if run.at == At::Fetching {
            run.saved = saved;
            Step::show(Card::Reading { saved }, act)
        } else {
            Step::new(act)
        }
    }

    /// A step went as `answer` says, with `live` signed in now.
    pub fn answer(&mut self, lane: Lane, live: Option<Live>, answer: Answer) -> Step {
        match lane {
            Lane::Main => self.sync_answer(live, answer),
            Lane::Batch => self.saved(live, answer.count),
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
        let provider = self.provider;
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        match run.at.clone() {
            At::Adopting if provider.writes_as_it_reads() => self.to(At::Marking, Act::MarkPending),
            At::Adopting | At::Marking => self.to(At::Fetching, Act::Fetch),
            At::ReadingSignature => {
                self.signature = answer.text;
                let step = self.to(At::Fetching, Act::Fetch);
                Step {
                    card: Some(Card::Reading { saved: 0 }),
                    ..step
                }
            }
            At::Fetching => {
                run.fetched = Answer {
                    playlists: Some(0),
                    favorites: Some(0),
                    ..answer
                };
                self.fetched()
            }
            At::Counting => {
                if answer.fault.is_none() && answer.count == run.fetched.count {
                    let card = run.synced_card(true);
                    return self.end_with(card, live);
                }
                self.save_all()
            }
            At::Saving => self.to(At::Pruning, Act::Prune),
            At::Replacing | At::Pruning => self.to(At::Showing, Act::ShowLibrary),
            At::Showing if provider == Provider::Plex => {
                self.signature = run.fetched.text.clone();
                match self.signature.clone() {
                    Some(text) => self.to(At::SavingSignature, Act::SaveSignature(text)),
                    None => self.synced(live),
                }
            }
            At::Showing => self.settle(),
            At::Settling => self.to(At::LoadingExtras, Act::LoadExtras),
            At::LoadingExtras => {
                run.fetched.playlists = answer.playlists;
                run.fetched.favorites = answer.favorites;
                self.synced(live)
            }
            At::SavingSignature => self.synced(live),
            At::Asking(fault) => {
                // It answers, so only the sync itself failed.
                let checked = Checked {
                    reachable: Some(true),
                    signed_in: Some(true),
                };
                self.fail(fault, Reason::LibraryOnly, checked, live)
            }
            At::GivingUp(fault) => self.fail(fault, static_reason(fault), Checked::default(), live),
            At::Recording | At::Failed => self.end(live),
        }
    }

    fn fetched(&mut self) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        let fetched = &run.fetched;
        match self.provider {
            // An empty library never takes the songs already here out: a
            // server that suddenly lists nothing is more likely broken than
            // emptied.
            Provider::Subsonic | Provider::Webdav if fetched.count == 0 => self.settle(),
            Provider::Subsonic | Provider::Webdav if fetched.complete => {
                self.to(At::Pruning, Act::Prune)
            }
            Provider::Subsonic | Provider::Webdav => self.to(At::Showing, Act::ShowLibrary),
            Provider::Jellyfin if fetched.count == 0 => self.settle(),
            Provider::Jellyfin => self.to(At::Replacing, Act::Replace),
            // The signature only describes the server: the songs may have
            // gone from the library since, so they are counted too.
            Provider::Plex if fetched.text.is_some() && fetched.text == self.signature => {
                self.to(At::Counting, Act::Count)
            }
            Provider::Plex => self.save_all(),
        }
    }

    fn save_all(&mut self) -> Step {
        let tracks = self.run.as_ref().map_or(0, |run| run.fetched.count);
        let step = self.to(At::Saving, Act::SaveAll);
        Step {
            card: Some(Card::Saving { tracks }),
            ..step
        }
    }

    /// The songs are in. A sync that missed albums because the server was
    /// changing stays on record, to run again; one that would only fail the
    /// same way doesn't.
    fn settle(&mut self) -> Step {
        let keeps = self.run.as_ref().is_some_and(|r| r.fetched.worth_resuming);
        if self.provider.writes_as_it_reads() && !keeps {
            self.to(At::Settling, Act::ClearPending)
        } else {
            self.to(At::LoadingExtras, Act::LoadExtras)
        }
    }

    fn synced(&mut self, live: Option<Live>) -> Step {
        let Some(run) = self.run.as_mut() else {
            return Step::new(Act::Over);
        };
        let card = run.synced_card(false);
        // A sync that waited behind another account's syncs whoever is signed
        // in when it starts, which may not be who it was asked for.
        match run.record.take().filter(|r| *r == run.live.account) {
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
            // Records that only save work later, and a count: without an
            // answer everything is written again.
            At::Marking
            | At::ReadingSignature
            | At::Counting
            | At::Settling
            | At::LoadingExtras
            | At::SavingSignature
            | At::Recording
            | At::GivingUp(_)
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
            Provider::Subsonic | Provider::Webdav if !fault.worth_retrying() => {
                self.to(At::GivingUp(fault), Act::ClearPending)
            }
            _ => self.fail(fault, static_reason(fault), Checked::default(), live),
        })
    }

    fn fail(&mut self, fault: Fault, reason: Reason, checked: Checked, live: Option<Live>) -> Step {
        let saved = self.run.as_ref().map_or(0, |run| run.saved);
        let card = Card::Failed {
            reason,
            saved,
            retried: self.provider.writes_as_it_reads() && fault.worth_retrying(),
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
        Step::new(Act::ReadPending)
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
                let (Some(live), Some(pending)) = (live, answer.text) else {
                    return self.resumed();
                };
                if pending != live.account {
                    self.resuming = Some(Resuming::Dropping);
                    return Step::new(Act::ClearPending);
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
                        Step::new(Act::ReadPending)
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
