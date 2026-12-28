//! What casting does when: which device, which track, what the app shows of it
//! and what goes back to the phone. It decides and does nothing itself. Every
//! call answers with the [Step]s to carry out, in order: some are the agent's,
//! the rest are Dart's (`DefaultCastService`, lib/core/services/cast/).
//!
//! What is played:
//!
//!  - on connecting, the phone's current track, from where the phone was,
//!    playing or paused as the phone was;
//!  - from then on each new current track, asked for at that moment, since its
//!    address holds a login that may have changed.
//!
//! The app is casting once the device has taken a track, which is when the
//! phone goes silent. Until then, and when a track can't be cast, the phone's
//! own playback is left alone.
//!
//! Every wait can be overtaken: by leaving, another device, the next track.
//! So each question carries a number, and an answer to an older one does
//! nothing.

use std::net::{Ipv4Addr, SocketAddrV4};

use super::agent::{Over, Report, Track};
use super::session::{Command, End, Event, Playback};

/// How far one nudge moves the device's volume.
const NUDGE: f64 = 0.1;

/// `CastAvailability`, but for a platform that has no casting.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Stage {
    #[default]
    Idle,
    Discovering,
    Connecting,
    Connected,
    Error,
}

/// Something to tell the user: see `CastNotice` in `api/cast.rs`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Notice {
    SearchFailed,
    LocalNetworkOff,
    Unreachable,
    NotGenuine,
    ChangedDevice,
    CannotRemember,
    NoPlayer,
    ConnectionLost,
    StoppedElsewhere,
    LocalTrack,
    SignInNeeded,
    TrackUnavailable,
    TrackNotPlayed,
}

/// A device on the network, and where it says it answers.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub address: SocketAddrV4,
}

/// What was announced on the network, by anybody.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Answer {
    /// What the service is called.
    pub service: String,
    pub host: String,
    pub port: u16,
    /// Stays the same when the device is renamed or gets another address,
    /// which is what remembering it needs.
    pub id: Option<String>,
    /// The name its owner gave it.
    pub name: Option<String>,
    pub model: Option<String>,
}

impl Answer {
    /// None when it can't be reached: the agent speaks IPv4, as every Cast
    /// device does.
    fn device(self) -> Option<Device> {
        let said = |text: Option<String>| {
            let text = text.as_deref().map(str::trim).filter(|t| !t.is_empty());
            text.map(str::to_owned)
        };
        let host = self.host.parse::<Ipv4Addr>().ok()?;
        Some(Device {
            id: said(self.id).unwrap_or_else(|| self.service.clone()),
            name: said(self.name)
                .or_else(|| said(self.model))
                .unwrap_or(self.service),
            address: SocketAddrV4::new(host, self.port),
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Volume {
    pub level: f64,
    pub muted: bool,
    pub controllable: bool,
}

/// What the app shows, as `CastState`.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct View {
    pub stage: Stage,
    pub devices: Vec<Device>,
    /// The device being connected to, or connected.
    pub device: Option<Device>,
    pub notice: Option<Notice>,
    /// The device has the current track, and the phone is silent.
    pub is_casting: bool,
    /// The device's own, once it said.
    pub volume: Option<Volume>,
}

/// What the device is doing, as `CastPlaybackStatus`. The phone goes on from
/// this position when casting ends.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Doing {
    /// None when nothing is loaded.
    pub state: Option<Playback>,
    pub position: u64,
    pub duration: u64,
}

/// The phone's own player, which has the queue whatever plays it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Phone {
    /// The current track. Compared as it is: another server's copy of the same
    /// song is another track.
    pub uri: Option<String>,
    /// Whether it is on a server, and not a file here.
    pub is_castable: bool,
    /// Playing, or about to.
    pub is_playing: bool,
    pub is_completed: bool,
    pub position: u64,
}

/// A track's real address, and what it says about itself.
#[derive(Clone, PartialEq, Eq, Default)]
pub struct Offer {
    pub url: String,
    pub content_type: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub artwork: Option<String>,
    pub duration: Option<u64>,
    /// Whether the user lets the device show the rest of it.
    pub may_show: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Step {
    Show(View),
    ShowPlayback(Doing),
    /// Ask whether the network may be used, and answer [Desk::network].
    AskNetwork(u64),
    /// Look for devices, until told to stop.
    Search,
    StopSearch,
    /// Read what is remembered of this device, for [Desk::pin].
    ReadPin {
        connection: u64,
        device: String,
    },
    /// Remember it, read that back, and answer [Desk::remembered].
    Remember {
        connection: u64,
        device: String,
        fingerprint: String,
    },
    /// Get the current track's address, for [Desk::resolved].
    Resolve {
        handoff: u64,
    },
    // For the agent.
    Open {
        connection: u64,
        address: SocketAddrV4,
        known: Option<String>,
    },
    Load(Track),
    Tell(Command),
    /// Leave, and listen to it no more.
    Close,
}

/// How a track on its way to the device is to start.
#[derive(Debug, Clone, Copy)]
struct Start {
    position: u64,
    paused: bool,
    /// Handed to the agent, which takes changes from there.
    sent: bool,
}

#[derive(Debug, Default)]
pub struct Desk {
    view: View,
    /// Goes up whenever a search starts or ends.
    search: u64,
    is_searching: bool,
    /// Goes up with every device picked or left.
    connection: u64,
    is_open: bool,
    /// What the device is remembered by, if it was used before.
    known: Option<String>,
    volume: Option<Volume>,
    /// The track being handed over, or on the device.
    track: Option<String>,
    /// Goes up with every track, and names it to the agent.
    handoff: u64,
    /// Until the device has taken the track.
    start: Option<Start>,
    steps: Vec<Step>,
}

impl Desk {
    /// A new desk to go on with after `broken`, whose questions nobody will
    /// answer.
    pub fn after(broken: &Desk) -> Self {
        let mut desk = Desk {
            search: broken.search + 1,
            connection: broken.connection + 1,
            handoff: broken.handoff + 1,
            is_open: true,
            is_searching: true,
            ..Desk::default()
        };
        desk.end_search();
        desk.view.stage = Stage::Connecting; // So that what comes is news.
        desk.fail(Some(Notice::ConnectionLost));
        desk
    }

    /// What to do since the last time this was called.
    pub fn take_steps(&mut self) -> Vec<Step> {
        std::mem::take(&mut self.steps)
    }

    fn step(&mut self, step: Step) {
        self.steps.push(step);
    }

    fn show(&mut self, view: View) {
        if view != self.view {
            self.view = view;
            self.step(Step::Show(self.view.clone()));
        }
    }

    fn show_playback(&mut self, doing: Doing) {
        self.step(Step::ShowPlayback(doing));
    }

    fn show_connected(&mut self, notice: Option<Notice>, is_casting: bool) {
        self.show(View {
            stage: Stage::Connected,
            devices: self.view.devices.clone(),
            device: self.view.device.clone(),
            notice,
            is_casting,
            volume: self.volume,
        });
    }

    // Finding devices.

    pub fn start_discovery(&mut self) {
        if matches!(
            self.view.stage,
            Stage::Connecting | Stage::Connected | Stage::Discovering
        ) {
            return;
        }
        self.search += 1;
        // Why the last session ended is still worth reading while this looks.
        let notice = self
            .view
            .notice
            .filter(|notice| !matches!(notice, Notice::SearchFailed | Notice::LocalNetworkOff));
        self.show(View {
            stage: Stage::Discovering,
            notice,
            ..View::default()
        });
        self.step(Step::AskNetwork(self.search));
    }

    pub fn network(&mut self, search: u64, is_allowed: bool) {
        if search != self.search {
            return;
        }
        if is_allowed {
            self.is_searching = true;
            return self.step(Step::Search);
        }
        self.show(View {
            stage: Stage::Error,
            notice: Some(Notice::LocalNetworkOff),
            ..View::default()
        });
    }

    /// Something answered. One that did before may have moved.
    pub fn found(&mut self, answer: Answer) {
        let Some(device) = answer.device().filter(|_| self.is_searching) else {
            return;
        };
        let mut view = self.view.clone();
        match view.devices.iter_mut().find(|known| known.id == device.id) {
            Some(known) => *known = device,
            None => view.devices.push(device),
        }
        self.show(view);
    }

    pub fn search_failed(&mut self) {
        if self.is_searching {
            self.end_search();
            self.show(View {
                stage: Stage::Error,
                notice: Some(Notice::SearchFailed),
                ..self.view.clone()
            });
        }
    }

    pub fn stop_discovery(&mut self) {
        self.end_search();
        if self.view.stage == Stage::Discovering {
            self.show(View {
                stage: Stage::Idle,
                ..self.view.clone()
            });
        }
    }

    fn end_search(&mut self) {
        self.search += 1;
        if std::mem::take(&mut self.is_searching) {
            self.step(Step::StopSearch);
        }
    }

    // The session.

    pub fn connect(&mut self, device: &str) {
        self.end_search();
        self.close();
        let found = self.view.devices.iter().find(|found| found.id == device);
        let Some(picked) = found.cloned() else {
            return self.fail(Some(Notice::Unreachable));
        };
        self.show(View {
            stage: Stage::Connecting,
            devices: self.view.devices.clone(),
            device: Some(picked),
            ..View::default()
        });
        self.show_playback(Doing::default());
        self.step(Step::ReadPin {
            connection: self.connection,
            device: device.into(),
        });
    }

    /// What the picked device is remembered by, None when it wasn't used
    /// before.
    pub fn pin(&mut self, connection: u64, known: Option<String>) {
        if connection != self.connection || self.is_open {
            return;
        }
        let Some(address) = self.view.device.as_ref().map(|device| device.address) else {
            return;
        };
        self.known = known.as_deref().map(plain);
        if self.known.as_deref() == Some("") {
            // Something was remembered, and it isn't there any more.
            return self.pin_unreadable(connection);
        }
        self.is_open = true;
        self.step(Step::Open {
            connection,
            address,
            known: self.known.clone(),
        });
    }

    /// "Can't tell" isn't "never used": it could be another device.
    pub fn pin_unreadable(&mut self, connection: u64) {
        if connection == self.connection {
            self.fail(Some(Notice::CannotRemember));
        }
    }

    /// What reading it back gave, after [Step::Remember]. Anything but what
    /// was to be remembered, and the next device to answer to this name would
    /// be trusted blindly.
    pub fn remembered(&mut self, connection: u64, fingerprint: &str, stored: Option<&str>) {
        if connection != self.connection || self.view.stage != Stage::Connecting {
            return;
        }
        match stored {
            Some(stored) if plain(stored) == plain(fingerprint) => self.connected(),
            _ => self.fail(Some(Notice::CannotRemember)),
        }
    }

    /// The device is the right one. Dart now says what the phone is doing.
    fn connected(&mut self) {
        self.show_connected(None, false);
    }

    pub fn disconnect(&mut self) {
        self.fail(None);
    }

    /// The session is over, or never came to be.
    fn fail(&mut self, notice: Option<Notice>) {
        self.end_search();
        self.close();
        // This goes first: the phone goes on from the position in the
        // playback it was last shown.
        self.show(View {
            stage: match notice {
                None => Stage::Idle,
                Some(_) => Stage::Error,
            },
            devices: self.view.devices.clone(),
            notice,
            ..View::default()
        });
        self.show_playback(Doing::default());
    }

    fn close(&mut self) {
        self.connection += 1;
        self.handoff += 1;
        self.known = None;
        self.volume = None;
        self.track = None;
        self.start = None;
        if std::mem::take(&mut self.is_open) {
            self.step(Step::Close);
        }
    }

    /// Something the agent said about the session it opened for `connection`.
    pub fn heard(&mut self, connection: u64, report: Report) {
        if connection != self.connection || !self.is_open {
            return;
        }
        match report {
            Report::Event(Event::Ready { fingerprint }) => self.ready(fingerprint),
            Report::Event(Event::Volume {
                level,
                muted,
                controllable,
            }) => {
                self.volume = Some(Volume {
                    level,
                    muted,
                    controllable,
                });
                if self.view.stage == Stage::Connected {
                    self.show_connected(self.view.notice, self.view.is_casting);
                }
            }
            Report::Event(Event::Playback {
                state,
                position,
                duration,
            }) => {
                // Until it took the current track, it is still talking about
                // the one before.
                if self.view.is_casting && self.start.is_none() {
                    self.show_playback(Doing {
                        state: Some(state),
                        position,
                        duration: duration.unwrap_or(0),
                    });
                }
            }
            Report::Event(Event::Accepted(id)) if id == self.handoff => self.accepted(),
            Report::Event(Event::Rejected(id)) if id == self.handoff => {
                // One that was playing goes on from there on the phone.
                self.not_playing(Some(Notice::TrackNotPlayed), self.start.is_none());
            }
            Report::Event(Event::Accepted(_) | Event::Rejected(_)) => {}
            Report::Event(Event::Ended(end)) | Report::Over(Over::Session(end)) => {
                self.fail(self.why(end));
            }
            Report::Over(Over::Unreachable | Over::NotLocal | Over::NoRelay) => {
                self.fail(Some(Notice::Unreachable));
            }
        }
    }

    fn why(&self, end: End) -> Option<Notice> {
        Some(match end {
            End::Left => return None,
            End::Refused(_) => Notice::NotGenuine,
            End::Changed => Notice::ChangedDevice,
            End::NoPlayer => Notice::NoPlayer,
            End::Lost if self.view.stage == Stage::Connected => Notice::ConnectionLost,
            End::Lost => Notice::Unreachable,
            End::TakenOver => Notice::StoppedElsewhere,
        })
    }

    fn ready(&mut self, fingerprint: String) {
        if self.known.is_some() {
            return self.connected();
        }
        if let Some(device) = &self.view.device {
            self.step(Step::Remember {
                connection: self.connection,
                device: device.id.clone(),
                fingerprint: plain(&fingerprint),
            });
        }
    }

    fn accepted(&mut self) {
        if let Some(start) = self.start.take() {
            self.show_playback(Doing {
                state: Some(Playback::Loading),
                position: start.position,
                duration: 0,
            });
        }
        self.show_connected(None, true);
    }

    // What to play.

    /// What the phone is doing, on connecting and at every change after: the
    /// device is kept on its current track.
    pub fn phone(&mut self, phone: &Phone) {
        if self.view.stage != Stage::Connected {
            return;
        }
        let Some(uri) = &phone.uri else {
            if self.track.take().is_some() {
                self.handoff += 1;
                self.not_playing(None, false);
            }
            return;
        };
        if self.track.as_ref() != Some(uri) {
            self.track = Some(uri.clone());
            return self.hand_over(phone);
        }
        // On its way to the device while the phone still plays: a pause on the
        // phone has to hold on the device too.
        let paused = !phone.is_playing;
        if !self.view.is_casting && self.start.is_some_and(|start| start.paused != paused) {
            self.set_paused(paused);
        }
    }

    fn hand_over(&mut self, phone: &Phone) {
        self.handoff += 1;
        if !phone.is_castable {
            return self.not_playing(Some(Notice::LocalTrack), false);
        }
        // Taking over from the phone goes on where it was; a new track while
        // the device is playing starts from its beginning.
        let takes_over = !self.view.is_casting;
        self.start = Some(Start {
            position: match takes_over && !phone.is_completed {
                true => phone.position,
                false => 0,
            },
            paused: takes_over && !phone.is_playing,
            sent: false,
        });
        if !takes_over {
            self.step(Step::Tell(Command::Pause));
            self.show_playback(Doing {
                state: Some(Playback::Loading),
                ..Doing::default()
            });
        }
        self.step(Step::Resolve {
            handoff: self.handoff,
        });
    }

    pub fn resolved(&mut self, handoff: u64, offer: Offer) {
        let Some(start) = self.start.as_mut().filter(|_| handoff == self.handoff) else {
            return;
        };
        start.sent = true;
        let (position, paused) = (start.position, start.paused);
        // What it is called is nobody's business but the user's.
        let details = |text: Option<String>| text.filter(|_| offer.may_show);
        let track = Track {
            id: handoff,
            url: offer.url,
            content_type: offer.content_type,
            title: details(offer.title),
            artist: details(offer.artist),
            album: details(offer.album),
            artwork: details(offer.artwork),
            duration: offer.duration,
            position,
            paused,
        };
        self.step(Step::Load(track));
        if !self.view.is_casting {
            self.show_connected(None, false);
        }
    }

    /// The track's server wouldn't give its address.
    pub fn unresolved(&mut self, handoff: u64, is_signed_out: bool) {
        if handoff == self.handoff && self.start.is_some() {
            let notice = match is_signed_out {
                true => Notice::SignInNeeded,
                false => Notice::TrackUnavailable,
            };
            self.not_playing(Some(notice), false);
        }
    }

    /// The current track isn't playing on the device. Playback goes back to
    /// the phone; the session stays for the next track.
    fn not_playing(&mut self, notice: Option<Notice>, keeps_position: bool) {
        self.start = None;
        self.step(Step::Tell(Command::Clear));
        // The phone goes on from the position in the last playback it was
        // shown. That of another track is no use to it.
        if !keeps_position {
            self.show_playback(Doing::default());
        }
        self.show_connected(notice, false);
        if keeps_position {
            self.show_playback(Doing::default());
        }
    }

    // The user's controls.

    pub fn set_paused(&mut self, paused: bool) {
        if let Some(start) = &mut self.start {
            start.paused = paused;
            if !start.sent {
                return;
            }
        }
        self.tell(match paused {
            true => Command::Pause,
            false => Command::Play,
        });
    }

    pub fn seek(&mut self, position: u64) {
        if let Some(start) = &mut self.start {
            start.position = position;
            if !start.sent {
                return;
            }
        }
        self.tell(Command::Seek(position));
    }

    pub fn set_volume(&mut self, level: f64) {
        if self.has_volume_control() {
            self.tell(Command::SetVolume(level.clamp(0.0, 1.0)));
        }
    }

    pub fn nudge_volume(&mut self, up: bool) {
        let level = self.volume.map_or(0.0, |volume| volume.level);
        self.set_volume(if up { level + NUDGE } else { level - NUDGE });
    }

    pub fn set_muted(&mut self, muted: bool) {
        if self.has_volume_control() {
            self.tell(Command::SetMuted(muted));
        }
    }

    fn has_volume_control(&self) -> bool {
        self.view.volume.is_some_and(|volume| volume.controllable)
    }

    /// Asks where the device is, after a time without looking.
    pub fn refresh(&mut self) {
        self.tell(Command::Refresh);
    }

    fn tell(&mut self, command: Command) {
        if self.is_open {
            self.step(Step::Tell(command));
        }
    }
}

/// A fingerprint in one shape, so that how it was written can't decide whether
/// two are the same. Only case and what separates a printed one goes: `-` and
/// `_` are digits in base64.
fn plain(fingerprint: &str) -> String {
    fingerprint
        .chars()
        .filter(|c| *c != ':' && !c.is_whitespace())
        .flat_map(char::to_lowercase)
        .collect()
}
