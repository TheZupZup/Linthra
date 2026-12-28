//! One session with a receiver, from the first byte to the last, without a
//! socket or a clock: bytes, commands and the time go in, bytes and events
//! come out. `agent.rs` connects it to the real ones.
//!
//! The order is fixed. The receiver proves what it is ([device_auth]) before
//! it is told anything at all; then its media player is started, and only once
//! that answered can something be loaded.

use std::collections::VecDeque;

use super::device_auth::{self, Nonce, Refused, Roots};
use super::wire::{Message, Payload, Unframer};
use crate::subsonic::json::{self, Value};

/// Google's own player, which is on every Cast device: it plays a URL and
/// shows a title and a cover.
const PLAYER: &str = "CC1AD845";

const SENDER: &str = "sender-0";
const RECEIVER: &str = "receiver-0";

const CONNECTION: &str = "urn:x-cast:com.google.cast.tp.connection";
const HEARTBEAT: &str = "urn:x-cast:com.google.cast.tp.heartbeat";
const PLATFORM: &str = "urn:x-cast:com.google.cast.receiver";
const MEDIA: &str = "urn:x-cast:com.google.cast.media";

/// Milliseconds on a clock that only goes forward.
pub type Millis = u64;

/// How long the receiver has to prove itself.
const PROOF: Millis = 10_000;
/// How long its player may take to start. A TV may have to wake up first.
const LAUNCH: Millis = 30_000;
/// How long it may take to answer a LOAD, which it does once it has read the
/// start of the track: the server may have to wake a disk or a transcoder.
const LOAD: Millis = 45_000;
/// How long to wait for the player to stop when leaving.
const LEAVE: Millis = 2_000;
const PING_EVERY: Millis = 5_000;
/// Silence for this long means the receiver is gone.
const SILENCE: Millis = 15_000;
/// How often a playing receiver is asked where it is. It volunteers every
/// change; this only corrects drift.
const STATUS_EVERY: Millis = 10_000;

/// Something to play, at an address the receiver can reach.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Item {
    /// Tells one handoff from another; never reused within a session.
    pub id: u64,
    pub url: String,
    pub content_type: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub duration: Option<Millis>,
    pub artwork: Option<String>,
    /// Where to start.
    pub position: Millis,
    /// Load it without starting to play.
    pub paused: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Command {
    Load(Item),
    /// Nothing is to be played any more; the session stays.
    Clear,
    Play,
    Pause,
    Seek(Millis),
    SetVolume(f64),
    SetMuted(bool),
    /// Ask where playback is, after a time without looking.
    Refresh,
    Leave,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Playback {
    Loading,
    Playing,
    Paused,
    /// Played to its end.
    Finished,
}

/// Why a session is over.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum End {
    /// Asked for.
    Left,
    /// It could not prove it is a Cast device.
    Refused(Refused),
    /// It is a Cast device, but not the one that was used under this name.
    Changed,
    /// Its media player did not start.
    NoPlayer,
    /// It went away, or stopped answering.
    Lost,
    /// Its player was closed, or somebody else started something on it.
    TakenOver,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    /// The device proved itself and its player is up.
    Ready {
        fingerprint: String,
    },
    Volume {
        level: f64,
        muted: bool,
        controllable: bool,
    },
    Playback {
        state: Playback,
        position: Millis,
        duration: Option<Millis>,
    },
    /// The receiver took this item: any earlier one is over.
    Accepted(u64),
    /// This item isn't going to play. An earlier one may still be playing.
    Rejected(u64),
    Ended(End),
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum Phase {
    Proving {
        until: Millis,
    },
    Launching {
        request: i64,
        answered: bool,
        until: Millis,
    },
    Ready,
    Leaving {
        until: Millis,
    },
    Over,
}

/// The running player, as the receiver named it.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Player {
    transport: String,
    session: String,
}

/// The item the receiver last took.
#[derive(Debug)]
struct Current {
    item: Item,
    media_session: i64,
    state: Playback,
    position: Millis,
    duration: Option<Millis>,
    /// The receiver let go of it (it ended, was stopped, or failed): playing
    /// it again takes a new LOAD.
    released: bool,
}

struct Loading {
    item: Item,
    request: i64,
    /// The media session the receiver opened for it, once it named one.
    media_session: Option<i64>,
    until: Millis,
    /// What was asked for since: the receiver can't be told before it has
    /// taken the item.
    paused: bool,
    seek: Option<Millis>,
}

enum Next {
    Load(Item),
    Clear,
}

pub struct Session<'a> {
    roots: &'a Roots<'a>,
    peer: Vec<u8>,
    nonce: Nonce,
    /// The device this has to be, when it was used before.
    known: Option<String>,
    fingerprint: String,
    phase: Phase,
    unframer: Unframer,
    player: Option<Player>,
    current: Option<Current>,
    loading: Option<Loading>,
    /// What to do once `loading` settles.
    next: Option<Next>,
    volume_known: bool,
    last_request: i64,
    heard: Millis,
    ping_at: Millis,
    status_at: Millis,
    output: Vec<u8>,
    events: VecDeque<Event>,
}

impl<'a> Session<'a> {
    /// Begins on a connection whose TLS certificate is `peer`, by asking the
    /// receiver to prove itself.
    pub fn new(
        roots: &'a Roots<'a>,
        peer: Vec<u8>,
        nonce: Nonce,
        known: Option<String>,
        now: Millis,
    ) -> Self {
        let mut session = Session {
            roots,
            peer,
            nonce,
            known,
            fingerprint: String::new(),
            phase: Phase::Proving { until: now + PROOF },
            unframer: Unframer::default(),
            player: None,
            current: None,
            loading: None,
            next: None,
            volume_known: false,
            last_request: 0,
            heard: now,
            ping_at: now,
            status_at: now,
            output: Vec::new(),
            events: VecDeque::new(),
        };
        session.send(
            RECEIVER,
            device_auth::NAMESPACE,
            Payload::Binary(device_auth::challenge(&nonce)),
        );
        session
    }

    /// The bytes to send, in order.
    pub fn take_output(&mut self) -> Vec<u8> {
        std::mem::take(&mut self.output)
    }

    pub fn next_event(&mut self) -> Option<Event> {
        self.events.pop_front()
    }

    pub fn is_over(&self) -> bool {
        self.phase == Phase::Over
    }

    /// When [Session::tick] has something to do next.
    pub fn deadline(&self) -> Millis {
        let mut at = Millis::MAX;
        match self.phase {
            Phase::Proving { until } | Phase::Leaving { until } => return until,
            Phase::Launching { until, .. } => at = until,
            Phase::Ready => {}
            Phase::Over => return at,
        }
        at = at.min(self.ping_at).min(self.heard + SILENCE);
        if let Some(loading) = &self.loading {
            at = at.min(loading.until);
        } else if self.is_playing() {
            at = at.min(self.status_at);
        }
        at
    }

    /// The connection is gone.
    pub fn disconnected(&mut self) {
        let end = match self.phase {
            Phase::Leaving { .. } => End::Left,
            _ => End::Lost,
        };
        self.end(end);
    }

    pub fn tick(&mut self, now: Millis) {
        // A phone that slept wakes up to timers long past, with the
        // receiver's answers still waiting to be read. That silence was ours.
        if now > self.deadline().saturating_add(PING_EVERY) {
            self.heard = now;
        }
        match self.phase {
            Phase::Proving { until } if now >= until => {
                return self.end(End::Refused(Refused::NoProof));
            }
            Phase::Launching { until, .. } if now >= until => return self.end(End::NoPlayer),
            Phase::Leaving { until } if now >= until => return self.end(End::Left),
            Phase::Launching { .. } | Phase::Ready => {}
            Phase::Proving { .. } | Phase::Leaving { .. } | Phase::Over => return,
        }
        if now >= self.heard + SILENCE {
            return self.end(End::Lost);
        }
        if self.loading.as_ref().is_some_and(|l| now >= l.until) {
            return self.end(End::Lost);
        }
        if now >= self.ping_at {
            self.ping_at = now + PING_EVERY;
            self.send_text(RECEIVER, HEARTBEAT, "{\"type\":\"PING\"}".into());
        }
        if self.loading.is_none() && self.is_playing() && now >= self.status_at {
            self.ask_status(now);
        }
    }

    pub fn received(&mut self, bytes: &[u8], now: Millis) {
        self.unframer.push(bytes);
        self.heard = now;
        while !self.is_over() {
            match self.unframer.next() {
                Ok(Some(message)) => self.message(message, now),
                Ok(None) => return,
                Err(_) if matches!(self.phase, Phase::Proving { .. }) => {
                    self.end(End::Refused(Refused::NoProof));
                }
                Err(_) => self.end(End::Lost),
            }
        }
    }

    pub fn command(&mut self, command: Command, now: Millis) {
        if command == Command::Leave {
            return self.leave(now);
        }
        if self.phase != Phase::Ready {
            return;
        }
        match command {
            Command::Load(item) => self.then(Next::Load(item), now),
            Command::Clear => self.then(Next::Clear, now),
            Command::Play => self.play(now),
            Command::Pause => self.pause(),
            Command::Seek(position) => self.seek(position, now),
            Command::SetVolume(level) if level.is_finite() => {
                let level = level.clamp(0.0, 1.0);
                self.platform_request(&format!(
                    "\"type\":\"SET_VOLUME\",\"volume\":{{\"level\":{level}}}"
                ));
            }
            Command::SetVolume(_) => {}
            Command::SetMuted(muted) => {
                self.platform_request(&format!(
                    "\"type\":\"SET_VOLUME\",\"volume\":{{\"muted\":{muted}}}"
                ));
            }
            Command::Refresh => self.ask_status(now),
            Command::Leave => {}
        }
    }

    // What the receiver says.

    fn message(&mut self, message: Message, now: Millis) {
        if let Phase::Proving { .. } = self.phase {
            // Until it has proved itself, nothing else it says is listened to.
            return match message.payload {
                Payload::Binary(answer) if message.namespace == device_auth::NAMESPACE => {
                    self.proof(&answer, now);
                }
                _ => self.end(End::Refused(Refused::NoProof)),
            };
        }
        let Payload::Text(text) = &message.payload else {
            return;
        };
        let Some(body) = json::parse(text) else {
            return;
        };
        let kind = body.get("type").and_then(Value::as_str).unwrap_or("");
        let from_player = self
            .player
            .as_ref()
            .is_some_and(|player| player.transport == message.source);
        match (message.namespace.as_str(), kind) {
            (HEARTBEAT, "PING") => {
                self.send_text(&message.source, HEARTBEAT, "{\"type\":\"PONG\"}".into());
            }
            (CONNECTION, "CLOSE") if from_player || message.source == RECEIVER => {
                self.end(match self.phase {
                    Phase::Leaving { .. } => End::Left,
                    _ if from_player => End::TakenOver,
                    _ => End::Lost,
                });
            }
            (PLATFORM, _) if message.source == RECEIVER => self.platform(kind, &body, now),
            (MEDIA, _) if from_player && self.phase == Phase::Ready => {
                self.media(kind, &body, now);
            }
            _ => {}
        }
    }

    fn proof(&mut self, answer: &[u8], now: Millis) {
        let checked = device_auth::verify(answer, &self.nonce, &self.peer, self.roots, unix_time());
        match checked {
            Err(refused) => return self.end(End::Refused(refused)),
            Ok(fingerprint) => self.fingerprint = fingerprint,
        }
        if self
            .known
            .as_ref()
            .is_some_and(|known| *known != self.fingerprint)
        {
            return self.end(End::Changed);
        }
        self.send_text(RECEIVER, CONNECTION, CONNECT.into());
        let request = self.platform_request(&format!("\"type\":\"LAUNCH\",\"appId\":\"{PLAYER}\""));
        self.phase = Phase::Launching {
            request,
            answered: false,
            until: now + LAUNCH,
        };
        self.ping_at = now + PING_EVERY;
    }

    fn platform(&mut self, kind: &str, body: &Value, now: Millis) {
        let request = body.get("requestId").and_then(as_int);
        if let Phase::Launching {
            request: launch, ..
        } = self.phase
        {
            if request == Some(launch) && matches!(kind, "LAUNCH_ERROR" | "INVALID_REQUEST") {
                return self.end(End::NoPlayer);
            }
        }
        if kind != "RECEIVER_STATUS" {
            return;
        }
        let Some(status) = body.get("status") else {
            return;
        };
        self.volume(status.get("volume"));
        let player = running_player(status);
        match &mut self.phase {
            Phase::Launching {
                request: launch,
                answered,
                ..
            } => {
                // Another sender's player can be running already and be listed
                // in a status that isn't about ours. The answer to our LAUNCH
                // is; if it came before the player was up, the next status is.
                *answered |= request == Some(*launch);
                if let (true, Some(player)) = (*answered, player) {
                    self.ready(player, now);
                }
            }
            Phase::Ready if player != self.player => self.end(End::TakenOver),
            Phase::Leaving { .. } if player != self.player => self.end(End::Left),
            _ => {}
        }
    }

    fn ready(&mut self, player: Player, now: Millis) {
        self.send_text(&player.transport, CONNECTION, CONNECT.into());
        self.player = Some(player);
        self.phase = Phase::Ready;
        self.status_at = now + STATUS_EVERY;
        let fingerprint = self.fingerprint.clone();
        self.events.push_front(Event::Ready { fingerprint });
        if !self.volume_known {
            self.platform_request("\"type\":\"GET_STATUS\"");
        }
    }

    fn volume(&mut self, volume: Option<&Value>) {
        let Some(volume) = volume else { return };
        let Some(level) = volume.get("level").and_then(as_number) else {
            return;
        };
        self.volume_known = true;
        self.events.push_back(Event::Volume {
            level: level.clamp(0.0, 1.0),
            muted: volume.get("muted") == Some(&Value::Bool(true)),
            controllable: volume.get("controlType").and_then(Value::as_str) != Some("fixed"),
        });
    }

    fn media(&mut self, kind: &str, body: &Value, now: Millis) {
        let request = body.get("requestId").and_then(as_int);
        let answers_load = self
            .loading
            .as_ref()
            .is_some_and(|loading| request == Some(loading.request));
        match kind {
            "MEDIA_STATUS" => {
                let Some(Value::Array(entries)) = body.get("status") else {
                    return;
                };
                for entry in entries {
                    if self.phase == Phase::Ready {
                        self.media_status(entry, answers_load, now);
                    }
                }
            }
            "LOAD_FAILED" | "LOAD_CANCELLED" | "INVALID_REQUEST" | "INVALID_PLAYER_STATE"
                if answers_load =>
            {
                self.rejected(now);
            }
            // A pause that met the end of the track, say. What is really going
            // on is in the status.
            "INVALID_PLAYER_STATE" | "INVALID_REQUEST" if self.loading.is_none() => {
                self.status_at = now;
            }
            _ => {}
        }
    }

    fn media_status(&mut self, entry: &Value, answers_load: bool, now: Millis) {
        let Some(id) = entry.get("mediaSessionId").and_then(as_int) else {
            return;
        };
        let media = entry.get("media");
        let url = media
            .and_then(|media| media.get("contentId"))
            .and_then(Value::as_str);
        let state = entry.get("playerState").and_then(Value::as_str);
        let reason = entry.get("idleReason").and_then(Value::as_str);

        if let Some(loading) = &mut self.loading {
            // Until the LOAD settles, only what is about it counts: the item
            // before is being replaced, as asked.
            let is_previous = self
                .current
                .as_ref()
                .is_some_and(|current| current.media_session == id);
            let is_ours = answers_load
                || loading.media_session == Some(id)
                || url == Some(loading.item.url.as_str());
            if is_previous || !is_ours {
                return;
            }
            loading.media_session = Some(id);
            match (state, reason) {
                (Some("IDLE"), Some("ERROR" | "CANCELLED")) => return self.rejected(now),
                // Announced, not loaded yet.
                (Some("IDLE"), _) => return,
                _ => self.accepted(id, now),
            }
            if self.loading.is_some() {
                return; // The next one is already on its way.
            }
        }

        let Some(current) = &mut self.current else {
            return;
        };
        if current.media_session != id {
            // Something nobody here loaded.
            let other = url.is_some_and(|url| url != current.item.url);
            if other && state != Some("IDLE") {
                self.end(End::TakenOver);
            }
            return;
        }
        if current.released {
            return;
        }
        if let Some(duration) = media
            .and_then(|media| media.get("duration"))
            .and_then(as_millis)
            .filter(|duration| *duration > 0)
        {
            current.duration = Some(duration);
        }
        if let Some(position) = entry.get("currentTime").and_then(as_millis) {
            // An idle player reports 0, which isn't where it stopped.
            if state != Some("IDLE") {
                current.position = position;
            }
        }
        current.state = match (state, reason) {
            (Some("PLAYING"), _) => Playback::Playing,
            (Some("PAUSED"), _) => Playback::Paused,
            (Some("BUFFERING" | "LOADING"), _) => Playback::Loading,
            (Some("IDLE"), Some("FINISHED")) => {
                current.released = true;
                current.position = 0;
                Playback::Finished
            }
            // Stopped from the device or by voice: Play picks it up again.
            (Some("IDLE"), Some("CANCELLED")) => {
                current.released = true;
                Playback::Paused
            }
            (Some("IDLE"), Some("ERROR")) => {
                current.released = true;
                let id = current.item.id;
                self.events.push_back(Event::Rejected(id));
                Playback::Paused
            }
            (Some("IDLE"), Some("INTERRUPTED")) => return self.end(End::TakenOver),
            _ => return,
        };
        self.status_at = now + STATUS_EVERY;
        self.tell_playback();
    }

    fn tell_playback(&mut self) {
        let Some(current) = &self.current else { return };
        self.events.push_back(Event::Playback {
            state: current.state,
            position: current.position,
            duration: current.duration,
        });
    }

    // What Linthra asks for.

    /// Does `next` now, or once the LOAD on its way settles: a receiver that
    /// gets two at once can keep either.
    fn then(&mut self, next: Next, now: Millis) {
        if let Some(Next::Load(skipped)) = self.next.take() {
            self.events.push_back(Event::Rejected(skipped.id));
        }
        if self.loading.is_some() {
            self.next = Some(next);
            return;
        }
        match next {
            Next::Load(item) => self.load(item, now),
            Next::Clear => {
                if self.current.as_ref().is_some_and(|c| !c.released) {
                    self.media_command("STOP", "");
                }
                self.current = None;
            }
        }
    }

    fn load(&mut self, item: Item, now: Millis) {
        let request = self.player_request(&load_fields(&item));
        self.events.push_back(Event::Playback {
            state: Playback::Loading,
            position: item.position,
            duration: item.duration,
        });
        self.loading = Some(Loading {
            paused: item.paused,
            seek: None,
            item,
            request,
            media_session: None,
            until: now + LOAD,
        });
    }

    fn accepted(&mut self, media_session: i64, now: Millis) {
        let Some(loading) = self.loading.take() else {
            return;
        };
        self.events.push_back(Event::Accepted(loading.item.id));
        let started_paused = loading.item.paused;
        self.current = Some(Current {
            position: loading.item.position,
            duration: loading.item.duration,
            item: loading.item,
            media_session,
            state: Playback::Loading,
            released: false,
        });
        if self.next.is_some() {
            return self.settled(now); // Replaced already: don't bother.
        }
        match (loading.paused, started_paused) {
            (true, false) => self.media_command("PAUSE", ""),
            (false, true) => self.media_command("PLAY", ""),
            _ => {}
        }
        if let Some(position) = loading.seek {
            self.seek(position, now);
        }
    }

    fn rejected(&mut self, now: Millis) {
        let Some(loading) = self.loading.take() else {
            return;
        };
        self.events.push_back(Event::Rejected(loading.item.id));
        // Reloading the item that was playing failed: it isn't playing.
        if let Some(current) = &mut self.current {
            if current.item.id == loading.item.id {
                current.state = Playback::Paused;
            }
        }
        self.tell_playback();
        self.settled(now);
        if self.loading.is_none() {
            // The one before may still be playing; ask rather than guess.
            self.ask_status(now);
        }
    }

    fn settled(&mut self, now: Millis) {
        if let Some(next) = self.next.take() {
            self.then(next, now);
        }
    }

    /// The item that is on its way to the receiver and will be the one
    /// playing: whether it is to wait for Play.
    fn upcoming(&mut self) -> Option<&mut bool> {
        match (&mut self.next, &mut self.loading) {
            (Some(Next::Load(item)), _) => Some(&mut item.paused),
            (None, Some(loading)) => Some(&mut loading.paused),
            _ => None,
        }
    }

    fn play(&mut self, now: Millis) {
        if let Some(paused) = self.upcoming() {
            *paused = false;
            return;
        }
        match &self.current {
            Some(current) if current.released => self.reload(current.position, false, now),
            _ => self.media_command("PLAY", ""),
        }
    }

    fn pause(&mut self) {
        match self.upcoming() {
            Some(paused) => *paused = true,
            None => self.media_command("PAUSE", ""),
        }
    }

    fn seek(&mut self, position: Millis, now: Millis) {
        if let Some(Next::Load(item)) = &mut self.next {
            item.position = position;
            return;
        }
        if let Some(loading) = &mut self.loading {
            loading.seek = Some(position);
            return;
        }
        match &self.current {
            Some(current) if current.released => {
                let paused = current.state == Playback::Paused;
                self.reload(position, paused, now);
            }
            _ => self.media_command("SEEK", &format!(",\"currentTime\":{}", seconds(position))),
        }
    }

    /// Loads the current item again, which is how something the receiver let
    /// go of is played once more (repeat, or Play after a stop).
    fn reload(&mut self, position: Millis, paused: bool, now: Millis) {
        if let Some(current) = &self.current {
            let item = Item {
                position,
                paused,
                ..current.item.clone()
            };
            self.load(item, now);
        }
    }

    fn is_playing(&self) -> bool {
        self.current.as_ref().is_some_and(|c| {
            !c.released && matches!(c.state, Playback::Playing | Playback::Loading)
        })
    }

    fn ask_status(&mut self, now: Millis) {
        self.status_at = now + STATUS_EVERY;
        self.player_request("\"type\":\"GET_STATUS\"");
    }

    fn leave(&mut self, now: Millis) {
        match (&self.phase, &self.player) {
            (Phase::Leaving { .. } | Phase::Over, _) => {}
            (Phase::Ready, Some(player)) => {
                let stop = format!(
                    "\"type\":\"STOP\",\"sessionId\":{}",
                    quoted(&player.session)
                );
                self.platform_request(&stop);
                self.phase = Phase::Leaving { until: now + LEAVE };
            }
            _ => self.end(End::Left),
        }
    }

    fn end(&mut self, end: End) {
        if self.phase == Phase::Over {
            return;
        }
        self.phase = Phase::Over;
        self.events.push_back(Event::Ended(end));
    }

    // Sending.

    fn media_command(&mut self, kind: &str, more: &str) {
        let Some(current) = &self.current else { return };
        if current.released {
            return;
        }
        let id = current.media_session;
        self.player_request(&format!(
            "\"type\":\"{kind}\",\"mediaSessionId\":{id}{more}"
        ));
    }

    fn player_request(&mut self, fields: &str) -> i64 {
        let Some(player) = &self.player else { return 0 };
        let to = player.transport.clone();
        self.request(&to, MEDIA, fields)
    }

    fn platform_request(&mut self, fields: &str) -> i64 {
        self.request(RECEIVER, PLATFORM, fields)
    }

    fn request(&mut self, to: &str, namespace: &str, fields: &str) -> i64 {
        self.last_request += 1;
        let id = self.last_request;
        self.send_text(to, namespace, format!("{{\"requestId\":{id},{fields}}}"));
        id
    }

    fn send_text(&mut self, to: &str, namespace: &str, text: String) {
        self.send(to, namespace, Payload::Text(text));
    }

    fn send(&mut self, to: &str, namespace: &str, payload: Payload) {
        let message = Message {
            source: SENDER.into(),
            destination: to.into(),
            namespace: namespace.into(),
            payload,
        };
        self.output.extend_from_slice(&message.frame());
    }
}

#[cfg(fuzzing)]
impl<'a> Session<'a> {
    /// A session whose device proved itself, waiting for its player.
    pub fn proven(roots: &'a Roots<'a>) -> Self {
        let mut session = Self::new(roots, Vec::new(), Nonce::default(), None, 0);
        session.phase = Phase::Launching {
            request: 1,
            answered: false,
            until: LAUNCH,
        };
        session
    }

    /// `line` as a message: its first letter says who sends it, and where.
    pub fn hear(&mut self, line: &str, now: Millis) {
        let mut rest = line.chars();
        let (source, namespace) = match rest.next() {
            Some('m') => ("web-1", MEDIA),
            Some('c') => ("web-1", CONNECTION),
            Some('h') => (RECEIVER, HEARTBEAT),
            _ => (RECEIVER, PLATFORM),
        };
        let message = Message {
            source: source.into(),
            destination: SENDER.into(),
            namespace: namespace.into(),
            payload: Payload::Text(rest.as_str().into()),
        };
        self.received(&message.frame(), now);
    }
}

const CONNECT: &str = "{\"type\":\"CONNECT\",\"origin\":{}}";

/// The media player in a receiver's status, when it is running.
fn running_player(status: &Value) -> Option<Player> {
    let Some(Value::Array(apps)) = status.get("applications") else {
        return None;
    };
    let app = apps
        .iter()
        .find(|app| app.get("appId").and_then(Value::as_str) == Some(PLAYER))?;
    let text = |key| {
        app.get(key)
            .and_then(Value::as_str)
            .filter(|text| !text.is_empty())
            .map(str::to_owned)
    };
    Some(Player {
        transport: text("transportId")?,
        session: text("sessionId")?,
    })
}

/// A LOAD's fields. The receiver shows the title, the names and the cover.
fn load_fields(item: &Item) -> String {
    // With nothing to show, not even that: the receiver then has only the sound.
    let mut metadata = String::new();
    for (key, value) in [
        ("title", &item.title),
        ("artist", &item.artist),
        ("albumName", &item.album),
    ] {
        if let Some(value) = value {
            metadata += &format!(",\"{key}\":{}", quoted(value));
        }
    }
    if let Some(artwork) = &item.artwork {
        metadata += &format!(",\"images\":[{{\"url\":{}}}]", quoted(artwork));
    }
    if !metadata.is_empty() {
        metadata = format!(",\"metadata\":{{\"metadataType\":3{metadata}}}");
    }
    let duration = match item.duration {
        Some(duration) if duration > 0 => format!(",\"duration\":{}", seconds(duration)),
        _ => String::new(),
    };
    format!(
        "\"type\":\"LOAD\",\"autoplay\":{},\"currentTime\":{},\"media\":{{\"contentId\":{},\
         \"contentType\":{},\"streamType\":\"BUFFERED\"{duration}{metadata}}}",
        !item.paused,
        seconds(item.position),
        quoted(&item.url),
        quoted(&item.content_type),
    )
}

/// `text` as a JSON string.
fn quoted(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c < ' ' => out += &format!("\\u{:04x}", c as u32),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn seconds(millis: Millis) -> f64 {
    millis as f64 / 1000.0
}

fn as_int(value: &Value) -> Option<i64> {
    match value {
        Value::Int(n) => Some(*n),
        _ => None,
    }
}

fn as_number(value: &Value) -> Option<f64> {
    match value {
        Value::Int(n) => Some(*n as f64),
        Value::Float(n) => Some(*n),
        _ => None,
    }
    .filter(|n| n.is_finite())
}

/// Seconds as the receiver gives them. A negative or absurd time is none.
fn as_millis(value: &Value) -> Option<Millis> {
    as_number(value)
        .filter(|seconds| (0.0..1e9).contains(seconds))
        .map(|seconds| (seconds * 1000.0).round() as Millis)
}

/// The date, for checking certificates.
fn unix_time() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| since.as_secs() as i64)
}
