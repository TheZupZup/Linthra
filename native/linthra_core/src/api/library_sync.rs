//! The library syncs for `RemoteSyncController`
//! (lib/features/settings/source/): see `library_sync`. Dart carries out the
//! step it is given and answers how it went. Accounts cross as fingerprints,
//! never as sign-ins.
//!
//! A panic ends the sync with a failure on the card; what is in the library
//! stays.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::library_sync::{
    Act, Answer, Card, Desk, Fault, Lane, Live, Provider, Reason, Step, Why,
};

/// Whose library is synced (see `library_sync::Provider`).
pub enum SyncProvider {
    Subsonic,
    Jellyfin,
    Plex,
    Webdav,
}

/// Who is signed in (see `library_sync::Live`).
pub struct SyncLive {
    pub account: String,
    pub visit: i64,
}

impl SyncLive {
    fn core(self) -> Live {
        Live {
            account: self.account,
            visit: self.visit,
        }
    }
}

/// Why a sync is asked for (see `library_sync::Why`).
pub enum SyncWhy {
    Asked,
    Changed,
    Back,
    Resumed,
}

/// What an answer is about (see `library_sync::Lane`).
pub enum SyncLane {
    Main,
    Batch,
    Resume,
}

impl SyncLane {
    fn core(&self) -> Lane {
        match self {
            SyncLane::Main => Lane::Main,
            SyncLane::Batch => Lane::Batch,
            SyncLane::Resume => Lane::Resume,
        }
    }
}

/// What went wrong with a step (see `library_sync::Fault`).
pub enum SyncFault {
    Unreachable,
    Unauthorized,
    ServerError,
    Unexpected,
    Refused,
    Device,
}

/// Why a sync failed (see `library_sync::Reason`).
pub enum SyncReason {
    ServerUnreachable,
    SignInRequired,
    LibraryOnly,
    RetryLater,
    Generic,
}

/// How a step went (see `library_sync::Answer`).
#[frb]
pub struct SyncAnswer {
    pub fault: Option<SyncFault>,
    #[frb(default = false)]
    pub left_out: bool,
    pub text: Option<String>,
    #[frb(default = 0)]
    pub count: i64,
    #[frb(default = 0)]
    pub skipped: i64,
    #[frb(default = 0)]
    pub unread_albums: i64,
    #[frb(default = true)]
    pub complete: bool,
    #[frb(default = false)]
    pub worth_resuming: bool,
    /// None when they couldn't be loaded.
    pub playlists: Option<i64>,
    pub favorites: Option<i64>,
}

/// What the card shows (see `library_sync::Card`).
pub enum SyncShows {
    Idle,
    ConnectFirst,
    Reading,
    Saving,
    Synced,
    UpToDate,
    Failed,
}

/// What to do next (see `library_sync::Act`).
pub enum SyncAct {
    Over,
    Adopt,
    MarkPending,
    ClearPending,
    ReadPending,
    ReadSignature,
    SaveSignature,
    Fetch,
    Count,
    SaveAll,
    Replace,
    Prune,
    ShowLibrary,
    LoadExtras,
    RecordAccount,
    AskServer,
    Run,
    Resume,
    GoOn,
    Stop,
}

/// One step (see `library_sync::Step` and `library_sync::Card`), with only
/// what `shows` is about set.
pub struct SyncStep {
    pub begins: bool,
    pub act: SyncAct,
    /// The signature to save, or the account to record or to sync.
    pub text: Option<String>,
    /// What the card shows from now on, none when that doesn't change.
    pub shows: Option<SyncShows>,
    /// The songs saved so far, being saved, or synced.
    pub tracks: i64,
    pub skipped: i64,
    pub unread_albums: i64,
    pub complete: bool,
    /// None when they couldn't be loaded.
    pub playlists: Option<i64>,
    pub favorites: Option<i64>,
    pub reason: SyncReason,
    pub retried: bool,
    pub reachable: Option<bool>,
    pub signed_in: Option<bool>,
}

impl SyncStep {
    fn new(act: SyncAct) -> Self {
        SyncStep {
            begins: false,
            act,
            text: None,
            shows: None,
            tracks: 0,
            skipped: 0,
            unread_albums: 0,
            complete: true,
            playlists: Some(0),
            favorites: Some(0),
            reason: SyncReason::Generic,
            retried: false,
            reachable: None,
            signed_in: None,
        }
    }

    fn of(step: Step) -> Self {
        let mut text = None;
        let act = match step.act {
            Act::Over => SyncAct::Over,
            Act::Adopt => SyncAct::Adopt,
            Act::MarkPending => SyncAct::MarkPending,
            Act::ClearPending => SyncAct::ClearPending,
            Act::ReadPending => SyncAct::ReadPending,
            Act::ReadSignature => SyncAct::ReadSignature,
            Act::SaveSignature(signature) => {
                text = Some(signature);
                SyncAct::SaveSignature
            }
            Act::Fetch => SyncAct::Fetch,
            Act::Count => SyncAct::Count,
            Act::SaveAll => SyncAct::SaveAll,
            Act::Replace => SyncAct::Replace,
            Act::Prune => SyncAct::Prune,
            Act::ShowLibrary => SyncAct::ShowLibrary,
            Act::LoadExtras => SyncAct::LoadExtras,
            Act::RecordAccount(account) => {
                text = Some(account);
                SyncAct::RecordAccount
            }
            Act::AskServer => SyncAct::AskServer,
            Act::Run(account) => {
                text = Some(account);
                SyncAct::Run
            }
            Act::Resume => SyncAct::Resume,
            Act::GoOn => SyncAct::GoOn,
            Act::Stop => SyncAct::Stop,
        };
        let mut out = SyncStep {
            begins: step.begins,
            text,
            ..SyncStep::new(act)
        };
        if let Some(card) = step.card {
            out.show(card);
        }
        out
    }

    fn show(&mut self, card: Card) {
        self.shows = Some(match card {
            Card::Idle => SyncShows::Idle,
            Card::ConnectFirst => SyncShows::ConnectFirst,
            Card::Reading { saved } => {
                self.tracks = saved;
                SyncShows::Reading
            }
            Card::Saving { tracks } => {
                self.tracks = tracks;
                SyncShows::Saving
            }
            Card::Synced {
                tracks,
                skipped,
                unread_albums,
                complete,
                playlists,
                favorites,
                up_to_date,
            } => {
                self.tracks = tracks;
                self.skipped = skipped;
                self.unread_albums = unread_albums;
                self.complete = complete;
                self.playlists = playlists;
                self.favorites = favorites;
                if up_to_date {
                    SyncShows::UpToDate
                } else {
                    SyncShows::Synced
                }
            }
            Card::Failed {
                reason,
                saved,
                retried,
                checked,
            } => {
                self.reason = match reason {
                    Reason::ServerUnreachable => SyncReason::ServerUnreachable,
                    Reason::SignInRequired => SyncReason::SignInRequired,
                    Reason::LibraryOnly => SyncReason::LibraryOnly,
                    Reason::RetryLater => SyncReason::RetryLater,
                    Reason::Generic => SyncReason::Generic,
                };
                self.tracks = saved;
                self.retried = retried;
                self.reachable = checked.reachable;
                self.signed_in = checked.signed_in;
                SyncShows::Failed
            }
        });
    }
}

/// One provider's syncs (see `library_sync::Desk`).
#[frb(opaque)]
pub struct SyncDesk(Desk);

impl SyncDesk {
    fn ask(&mut self, rule: impl FnOnce(&mut Desk) -> Step) -> SyncStep {
        let desk = &mut self.0;
        let step = fail_safe(|| Some(SyncStep::of(rule(desk))), || None);
        step.unwrap_or_else(|| {
            self.0.abandon();
            SyncStep {
                shows: Some(SyncShows::Failed),
                ..SyncStep::new(SyncAct::Over)
            }
        })
    }

    #[frb(sync)]
    pub fn open(provider: SyncProvider) -> Self {
        SyncDesk(Desk::new(match provider {
            SyncProvider::Subsonic => Provider::Subsonic,
            SyncProvider::Jellyfin => Provider::Jellyfin,
            SyncProvider::Plex => Provider::Plex,
            SyncProvider::Webdav => Provider::Webdav,
        }))
    }

    #[frb(sync)]
    pub fn begin(
        &mut self,
        live: Option<SyncLive>,
        record: Option<String>,
        why: SyncWhy,
    ) -> SyncStep {
        let why = match why {
            SyncWhy::Asked => Why::Asked,
            SyncWhy::Changed => Why::Changed,
            SyncWhy::Back => Why::Back,
            SyncWhy::Resumed => Why::Resumed,
        };
        self.ask(|desk| desk.begin(live.map(SyncLive::core), record, why))
    }

    #[frb(sync)]
    pub fn answer(
        &mut self,
        lane: SyncLane,
        live: Option<SyncLive>,
        answer: SyncAnswer,
    ) -> SyncStep {
        let answer = Answer {
            fault: answer.fault.map(|fault| match fault {
                SyncFault::Unreachable => Fault::Unreachable,
                SyncFault::Unauthorized => Fault::Unauthorized,
                SyncFault::ServerError => Fault::ServerError,
                SyncFault::Unexpected => Fault::Unexpected,
                SyncFault::Refused => Fault::Refused,
                SyncFault::Device => Fault::Device,
            }),
            left_out: answer.left_out,
            text: answer.text,
            count: answer.count,
            skipped: answer.skipped,
            unread_albums: answer.unread_albums,
            complete: answer.complete,
            worth_resuming: answer.worth_resuming,
            playlists: answer.playlists,
            favorites: answer.favorites,
        };
        self.ask(|desk| desk.answer(lane.core(), live.map(SyncLive::core), answer))
    }
}
