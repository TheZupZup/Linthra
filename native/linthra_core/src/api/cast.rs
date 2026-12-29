//! Casting for `DefaultCastService` (lib/core/services/cast/): see
//! `cast::desk`, which decides, and `cast::agent`, which talks to the device.
//! Dart is left with what only the platform or a server's source can answer.
//!
//! Every call answers with what Dart is to do next, in order. When the device
//! says something in between, Dart gets a nudge and asks with
//! [CastDesk::news].
//!
//! A track's real address and login come in here and go no further than the
//! agent. The device gets an address on this phone instead.

use flutter_rust_bridge::frb;

use crate::cast::desk::{
    Answer, Desk, Device, Doing, Notice, Offer, Phone, Stage, Step, View, Volume,
};
use crate::cast::office::Office;
use crate::cast::session::Playback;
use crate::frb_generated::StreamSink;

/// How far along casting is, in `CastAvailability`'s order without its first.
pub enum CastStage {
    Idle,
    Discovering,
    Connecting,
    Connected,
    Error,
}

/// Something the cast sheet has to say. Worded by the UI (`castNoticeText`), in
/// the user's language.
pub enum CastNotice {
    /// The network couldn't be searched.
    SearchFailed,
    /// Android doesn't let Linthra on the local network (Android 17 asks).
    LocalNetworkOff,
    /// The device can't be reached.
    Unreachable,
    /// The device couldn't prove it is a genuine Cast device.
    NotGenuine,
    /// It isn't the device that was used under this name before.
    ChangedDevice,
    /// What device this was before can't be read or written, so it can't be
    /// checked.
    CannotRemember,
    /// The device is there, and wouldn't start its player.
    NoPlayer,
    /// The connection to the device was lost.
    ConnectionLost,
    /// Casting was stopped, or taken over, from somewhere else.
    StoppedElsewhere,
    /// The current track can't be cast: a file on this device, say, or in a
    /// format no Cast device plays.
    LocalTrack,
    /// The track's server needs a new sign-in.
    SignInNeeded,
    /// The track's server can't provide it right now.
    TrackUnavailable,
    /// The device wouldn't play the track.
    TrackNotPlayed,
}

pub enum CastDoing {
    Nothing,
    Loading,
    Playing,
    Paused,
    Finished,
}

/// What was announced on the network: a service's name and address, and the
/// `id`, `fn` and `md` of its TXT record.
pub struct CastAnswer {
    pub service: String,
    pub host: String,
    pub port: u16,
    pub id: Option<String>,
    pub name: Option<String>,
    pub model: Option<String>,
}

pub struct CastFound {
    pub id: String,
    pub name: String,
}

/// What the app shows, as `CastState`.
pub struct CastView {
    pub stage: CastStage,
    pub devices: Vec<CastFound>,
    pub device: Option<CastFound>,
    pub notice: Option<CastNotice>,
    pub is_casting: bool,
    /// None until the device said.
    pub volume: Option<f64>,
    pub muted: bool,
    pub has_volume_control: bool,
}

pub enum CastStepKind {
    /// Show `view`.
    ShowState,
    /// Show `doing`, `position_ms`, `duration_ms`.
    ShowPlayback,
    /// Ask whether the network may be used, and answer `network(number)`.
    AskNetwork,
    /// Look for devices and tell `found` of each, until told to stop.
    Search,
    StopSearch,
    /// Read what is remembered of `device`, and answer `pin(number)`.
    ReadPin,
    /// Remember `fingerprint` for `device`, read it back, and answer
    /// `remembered(number)`.
    Remember,
    /// Get the current track's address, and answer `resolved(number)`.
    Resolve,
}

/// One thing to do. The fields a kind doesn't name mean nothing.
pub struct CastStep {
    pub kind: CastStepKind,
    pub number: i64,
    pub view: Option<CastView>,
    pub doing: CastDoing,
    pub position_ms: i64,
    pub duration_ms: i64,
    pub device: String,
    pub fingerprint: String,
}

/// The phone's own player, which has the queue whatever plays it.
pub struct CastPhone {
    pub uri: Option<String>,
    /// Whether the track is on a server, and not a file here.
    pub is_castable: bool,
    pub is_playing: bool,
    pub is_completed: bool,
    pub position_ms: i64,
}

/// A track's real address, and what it says about itself, which the device
/// gets only if it `may_show` that.
pub struct CastOffer {
    pub url: String,
    pub content_type: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub artwork: Option<String>,
    pub duration_ms: Option<i64>,
    pub may_show: bool,
}

fn signed(value: u64) -> i64 {
    i64::try_from(value).unwrap_or(i64::MAX)
}

fn unsigned(value: i64) -> u64 {
    u64::try_from(value).unwrap_or(0)
}

impl CastFound {
    fn of(device: Device) -> Self {
        CastFound {
            id: device.id,
            name: device.name,
        }
    }
}

impl CastView {
    fn of(view: View) -> Self {
        let volume: Option<Volume> = view.volume;
        CastView {
            stage: match view.stage {
                Stage::Idle => CastStage::Idle,
                Stage::Discovering => CastStage::Discovering,
                Stage::Connecting => CastStage::Connecting,
                Stage::Connected => CastStage::Connected,
                Stage::Error => CastStage::Error,
            },
            devices: view.devices.into_iter().map(CastFound::of).collect(),
            device: view.device.map(CastFound::of),
            notice: view.notice.map(CastNotice::of),
            is_casting: view.is_casting,
            volume: volume.map(|volume| volume.level),
            muted: volume.is_some_and(|volume| volume.muted),
            has_volume_control: volume.is_some_and(|volume| volume.controllable),
        }
    }
}

impl CastNotice {
    fn of(notice: Notice) -> Self {
        match notice {
            Notice::SearchFailed => CastNotice::SearchFailed,
            Notice::LocalNetworkOff => CastNotice::LocalNetworkOff,
            Notice::Unreachable => CastNotice::Unreachable,
            Notice::NotGenuine => CastNotice::NotGenuine,
            Notice::ChangedDevice => CastNotice::ChangedDevice,
            Notice::CannotRemember => CastNotice::CannotRemember,
            Notice::NoPlayer => CastNotice::NoPlayer,
            Notice::ConnectionLost => CastNotice::ConnectionLost,
            Notice::StoppedElsewhere => CastNotice::StoppedElsewhere,
            Notice::LocalTrack => CastNotice::LocalTrack,
            Notice::SignInNeeded => CastNotice::SignInNeeded,
            Notice::TrackUnavailable => CastNotice::TrackUnavailable,
            Notice::TrackNotPlayed => CastNotice::TrackNotPlayed,
        }
    }
}

impl CastStep {
    fn new(kind: CastStepKind, number: u64) -> Self {
        CastStep {
            kind,
            number: signed(number),
            view: None,
            doing: CastDoing::Nothing,
            position_ms: 0,
            duration_ms: 0,
            device: String::new(),
            fingerprint: String::new(),
        }
    }

    /// None for what is the agent's to do, which never gets here.
    fn of(step: Step) -> Option<Self> {
        Some(match step {
            Step::Show(view) => CastStep {
                view: Some(CastView::of(view)),
                ..Self::new(CastStepKind::ShowState, 0)
            },
            Step::ShowPlayback(doing) => Self::playback(doing),
            Step::AskNetwork(search) => Self::new(CastStepKind::AskNetwork, search),
            Step::Search => Self::new(CastStepKind::Search, 0),
            Step::StopSearch => Self::new(CastStepKind::StopSearch, 0),
            Step::ReadPin { connection, device } => CastStep {
                device,
                ..Self::new(CastStepKind::ReadPin, connection)
            },
            Step::Remember {
                connection,
                device,
                fingerprint,
            } => CastStep {
                device,
                fingerprint,
                ..Self::new(CastStepKind::Remember, connection)
            },
            Step::Resolve { handoff } => Self::new(CastStepKind::Resolve, handoff),
            Step::Open { .. } | Step::Load(_) | Step::Tell(_) | Step::Close => return None,
        })
    }

    fn playback(doing: Doing) -> Self {
        CastStep {
            doing: match doing.state {
                None => CastDoing::Nothing,
                Some(Playback::Loading) => CastDoing::Loading,
                Some(Playback::Playing) => CastDoing::Playing,
                Some(Playback::Paused) => CastDoing::Paused,
                Some(Playback::Finished) => CastDoing::Finished,
            },
            position_ms: signed(doing.position),
            duration_ms: signed(doing.duration),
            ..Self::new(CastStepKind::ShowPlayback, 0)
        }
    }
}

/// Casting, from finding a device to leaving it. No call here waits for the
/// network.
#[frb(opaque)]
pub struct CastDesk(Office);

impl CastDesk {
    #[frb(sync)]
    pub fn new() -> Self {
        CastDesk(Office::default())
    }

    /// Says when there is something to pick up with [CastDesk::news].
    pub fn nudges(&self, sink: StreamSink<bool>) {
        self.0.on_news(move || {
            let _ = sink.add(true);
        });
    }

    fn ask(&self, decide: impl FnOnce(&mut Desk)) -> Vec<CastStep> {
        let steps = self.0.ask(decide).into_iter();
        steps.filter_map(CastStep::of).collect()
    }

    #[frb(sync)]
    pub fn news(&self) -> Vec<CastStep> {
        let steps = self.0.news().into_iter();
        steps.filter_map(CastStep::of).collect()
    }

    #[frb(sync)]
    pub fn start_discovery(&self) -> Vec<CastStep> {
        self.ask(Desk::start_discovery)
    }

    #[frb(sync)]
    pub fn stop_discovery(&self) -> Vec<CastStep> {
        self.ask(Desk::stop_discovery)
    }

    #[frb(sync)]
    pub fn network(&self, number: i64, is_allowed: bool) -> Vec<CastStep> {
        self.ask(|desk| desk.network(unsigned(number), is_allowed))
    }

    #[frb(sync)]
    pub fn found(&self, answer: CastAnswer) -> Vec<CastStep> {
        let answer = Answer {
            service: answer.service,
            host: answer.host,
            port: answer.port,
            id: answer.id,
            name: answer.name,
            model: answer.model,
        };
        self.ask(|desk| desk.found(answer))
    }

    #[frb(sync)]
    pub fn search_failed(&self) -> Vec<CastStep> {
        self.ask(Desk::search_failed)
    }

    #[frb(sync)]
    pub fn connect(&self, id: String) -> Vec<CastStep> {
        self.ask(|desk| desk.connect(&id))
    }

    /// `known`: none when the device wasn't used before.
    #[frb(sync)]
    pub fn pin(&self, number: i64, known: Option<String>) -> Vec<CastStep> {
        self.ask(|desk| desk.pin(unsigned(number), known))
    }

    /// Whether it was used before can't be told.
    #[frb(sync)]
    pub fn pin_unreadable(&self, number: i64) -> Vec<CastStep> {
        self.ask(|desk| desk.pin_unreadable(unsigned(number)))
    }

    /// `stored`: what is remembered now, none when that failed.
    #[frb(sync)]
    pub fn remembered(
        &self,
        number: i64,
        fingerprint: String,
        stored: Option<String>,
    ) -> Vec<CastStep> {
        self.ask(|desk| desk.remembered(unsigned(number), &fingerprint, stored.as_deref()))
    }

    #[frb(sync)]
    pub fn disconnect(&self) -> Vec<CastStep> {
        self.ask(Desk::disconnect)
    }

    /// What the phone is doing: once connected, and at every change after.
    #[frb(sync)]
    pub fn phone(&self, phone: CastPhone) -> Vec<CastStep> {
        let phone = Phone {
            uri: phone.uri,
            is_castable: phone.is_castable,
            is_playing: phone.is_playing,
            is_completed: phone.is_completed,
            position: unsigned(phone.position_ms),
        };
        self.ask(|desk| desk.phone(&phone))
    }

    #[frb(sync)]
    pub fn resolved(&self, number: i64, offer: CastOffer) -> Vec<CastStep> {
        let offer = Offer {
            url: offer.url,
            content_type: offer.content_type,
            title: offer.title,
            artist: offer.artist,
            album: offer.album,
            artwork: offer.artwork,
            duration: offer.duration_ms.map(unsigned),
            may_show: offer.may_show,
        };
        self.ask(|desk| desk.resolved(unsigned(number), offer))
    }

    #[frb(sync)]
    pub fn unresolved(&self, number: i64, is_signed_out: bool) -> Vec<CastStep> {
        self.ask(|desk| desk.unresolved(unsigned(number), is_signed_out))
    }

    #[frb(sync)]
    pub fn set_paused(&self, paused: bool) -> Vec<CastStep> {
        self.ask(|desk| desk.set_paused(paused))
    }

    #[frb(sync)]
    pub fn seek(&self, position_ms: i64) -> Vec<CastStep> {
        self.ask(|desk| desk.seek(unsigned(position_ms)))
    }

    #[frb(sync)]
    pub fn set_volume(&self, level: f64) -> Vec<CastStep> {
        self.ask(|desk| desk.set_volume(level))
    }

    #[frb(sync)]
    pub fn nudge_volume(&self, up: bool) -> Vec<CastStep> {
        self.ask(|desk| desk.nudge_volume(up))
    }

    #[frb(sync)]
    pub fn set_muted(&self, muted: bool) -> Vec<CastStep> {
        self.ask(|desk| desk.set_muted(muted))
    }

    /// Asks where the device is, after a time without looking.
    #[frb(sync)]
    pub fn refresh(&self) -> Vec<CastStep> {
        self.ask(Desk::refresh)
    }
}

/// What `file` is, by its ending, when a Cast device plays it. For files that
/// go to the device as they are.
#[frb(sync)]
pub fn cast_type_of(file: String) -> Option<String> {
    crate::cast::type_of(&file).map(str::to_owned)
}
