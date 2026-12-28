//! Casting for `AgentCastTransport` (lib/core/services/cast/): see
//! `cast::agent`. Dart hands over a track with its real address and hears
//! back what the receiver does; the receiver never hears that address.

use std::net::{Ipv4Addr, SocketAddrV4};
use std::sync::Mutex;

use flutter_rust_bridge::frb;

use crate::cast::agent::{Agent, Over, Report, Track};
use crate::cast::session::{Command, End, Event, Playback};
use crate::frb_generated::StreamSink;

/// What to play. Everything about it but the addresses is shown by the
/// receiver.
pub struct CastTrack {
    /// Names this handoff in the reports about it; never used twice.
    pub id: i64,
    pub url: String,
    pub content_type: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub duration_ms: Option<i64>,
    pub artwork: Option<String>,
    pub position_ms: i64,
    /// Load it, and wait for Play.
    pub paused: bool,
}

pub enum CastReportKind {
    /// The receiver proved itself (`fingerprint`) and can be given a track.
    Ready,
    /// `level`, `muted`, `controllable`.
    Volume,
    /// `playback`, `position_ms`, `duration_ms`.
    Playback,
    /// The receiver took track `id`.
    Accepted,
    /// Track `id` isn't going to play.
    Rejected,
    /// The session is over, because of `end`. Always the last report.
    Ended,
}

pub enum CastPlayback {
    Loading,
    Playing,
    Paused,
    Finished,
}

pub enum CastEnd {
    /// As asked.
    Left,
    /// It can't be reached.
    Unreachable,
    /// It could not prove it is a genuine Cast device.
    NotGenuine,
    /// It isn't the device that was used under this name before.
    Changed,
    /// It is reachable, and wouldn't start its player.
    NoPlayer,
    /// The connection was lost.
    Lost,
    /// It was stopped, or used, from somewhere else.
    TakenOver,
}

/// One thing that happened. `kind` says which of the rest means something.
pub struct CastReport {
    pub kind: CastReportKind,
    pub fingerprint: Option<String>,
    pub level: f64,
    pub muted: bool,
    pub controllable: bool,
    pub playback: CastPlayback,
    pub position_ms: i64,
    pub duration_ms: Option<i64>,
    pub id: i64,
    pub end: CastEnd,
}

impl CastReport {
    fn new(kind: CastReportKind) -> Self {
        CastReport {
            kind,
            fingerprint: None,
            level: 0.0,
            muted: false,
            controllable: false,
            playback: CastPlayback::Loading,
            position_ms: 0,
            duration_ms: None,
            id: 0,
            end: CastEnd::Lost,
        }
    }

    fn of(report: Report) -> Self {
        let event = match report {
            Report::Over(over) => {
                return CastReport {
                    end: end_of(over),
                    ..Self::new(CastReportKind::Ended)
                }
            }
            Report::Event(event) => event,
        };
        match event {
            Event::Ready { fingerprint } => CastReport {
                fingerprint: Some(fingerprint),
                ..Self::new(CastReportKind::Ready)
            },
            Event::Volume {
                level,
                muted,
                controllable,
            } => CastReport {
                level,
                muted,
                controllable,
                ..Self::new(CastReportKind::Volume)
            },
            Event::Playback {
                state,
                position,
                duration,
            } => CastReport {
                playback: match state {
                    Playback::Loading => CastPlayback::Loading,
                    Playback::Playing => CastPlayback::Playing,
                    Playback::Paused => CastPlayback::Paused,
                    Playback::Finished => CastPlayback::Finished,
                },
                position_ms: signed(position),
                duration_ms: duration.map(signed),
                ..Self::new(CastReportKind::Playback)
            },
            Event::Accepted(id) => CastReport {
                id: signed(id),
                ..Self::new(CastReportKind::Accepted)
            },
            Event::Rejected(id) => CastReport {
                id: signed(id),
                ..Self::new(CastReportKind::Rejected)
            },
            Event::Ended(end) => CastReport {
                end: end_of(Over::Session(end)),
                ..Self::new(CastReportKind::Ended)
            },
        }
    }
}

fn end_of(over: Over) -> CastEnd {
    match over {
        Over::Unreachable | Over::NotLocal | Over::NoRelay => CastEnd::Unreachable,
        Over::Session(End::Left) => CastEnd::Left,
        Over::Session(End::Refused(_)) => CastEnd::NotGenuine,
        Over::Session(End::Changed) => CastEnd::Changed,
        Over::Session(End::NoPlayer) => CastEnd::NoPlayer,
        Over::Session(End::Lost) => CastEnd::Lost,
        Over::Session(End::TakenOver) => CastEnd::TakenOver,
    }
}

fn signed(value: u64) -> i64 {
    i64::try_from(value).unwrap_or(i64::MAX)
}

fn unsigned(value: i64) -> u64 {
    u64::try_from(value).unwrap_or(0)
}

/// One session with one receiver. Everything else runs on the agent's own
/// threads, so no call here waits for the network.
#[frb(opaque)]
pub struct CastAgent(Mutex<Option<Agent>>);

impl CastAgent {
    #[frb(sync)]
    pub fn new() -> Self {
        CastAgent(Mutex::new(None))
    }

    /// Opens the session with the receiver at `host` (an IPv4 address).
    /// `known` is the fingerprint it had before, if it was used before.
    /// Only the first call does anything.
    pub fn open(
        &self,
        host: String,
        port: u16,
        known: Option<String>,
        sink: StreamSink<CastReport>,
    ) {
        let mut agent = self.0.lock().unwrap_or_else(|e| e.into_inner());
        if agent.is_some() {
            return;
        }
        let Ok(host) = host.parse::<Ipv4Addr>() else {
            let _ = sink.add(CastReport::of(Report::Over(Over::NotLocal)));
            return;
        };
        let address = SocketAddrV4::new(host, port);
        *agent = Some(Agent::open(address, known, move |report| {
            let _ = sink.add(CastReport::of(report));
        }));
    }

    #[frb(sync)]
    pub fn load(&self, track: CastTrack) {
        self.with(|agent| {
            agent.play(Track {
                id: unsigned(track.id),
                url: track.url,
                content_type: track.content_type,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration_ms.map(unsigned),
                artwork: track.artwork,
                position: unsigned(track.position_ms),
                paused: track.paused,
            });
        });
    }

    /// Stops what plays and keeps the session.
    #[frb(sync)]
    pub fn clear(&self) {
        self.tell(Command::Clear);
    }

    #[frb(sync)]
    pub fn play(&self) {
        self.tell(Command::Play);
    }

    #[frb(sync)]
    pub fn pause(&self) {
        self.tell(Command::Pause);
    }

    #[frb(sync)]
    pub fn seek(&self, position_ms: i64) {
        self.tell(Command::Seek(unsigned(position_ms)));
    }

    #[frb(sync)]
    pub fn set_volume(&self, level: f64) {
        self.tell(Command::SetVolume(level));
    }

    #[frb(sync)]
    pub fn set_muted(&self, muted: bool) {
        self.tell(Command::SetMuted(muted));
    }

    /// Asks where playback is, after a time without listening.
    #[frb(sync)]
    pub fn refresh(&self) {
        self.tell(Command::Refresh);
    }

    /// Ends the session. The relay goes with it.
    #[frb(sync)]
    pub fn leave(&self) {
        self.tell(Command::Leave);
    }

    fn tell(&self, command: Command) {
        self.with(|agent| agent.tell(command));
    }

    fn with(&self, order: impl FnOnce(&Agent)) {
        if let Some(agent) = &*self.0.lock().unwrap_or_else(|e| e.into_inner()) {
            order(agent);
        }
    }
}
