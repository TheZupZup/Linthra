//! A session driven by hand: the tests play the receiver and move the clock.

use std::sync::LazyLock;

use super::device_auth::{self, Nonce, Refused};
use super::session::*;
use super::testing::*;
use super::wire::{Message, Payload, Unframer};
use crate::subsonic::json::{self, Value};

const PLATFORM: &str = "urn:x-cast:com.google.cast.receiver";
const MEDIA: &str = "urn:x-cast:com.google.cast.media";
const HEARTBEAT: &str = "urn:x-cast:com.google.cast.tp.heartbeat";
const CONNECTION: &str = "urn:x-cast:com.google.cast.tp.connection";
static NONCE: LazyLock<Nonce> = LazyLock::new(|| device_auth::nonce().unwrap());

struct Table {
    session: Session<'static>,
    peer: Vec<u8>,
    now: Millis,
}

fn status(apps: &str) -> String {
    format!(
        "\"type\":\"RECEIVER_STATUS\",\"status\":{{\"applications\":[{apps}],\
         \"volume\":{{\"level\":0.5,\"muted\":false,\"controlType\":\"attenuation\"}}}}"
    )
}

const PLAYER: &str = "{\"appId\":\"CC1AD845\",\"transportId\":\"player-1\",\"sessionId\":\"s-1\"}";

impl Table {
    /// Connected, asked for proof, nothing answered.
    fn new(known: Option<String>) -> Self {
        let peer = connection().signed(&CONNECTION_KEY, &CONNECTION_KEY);
        Table {
            session: Session::new(static_roots(), peer.clone(), *NONCE, known, 0),
            peer,
            now: 0,
        }
    }

    /// Proved, launched, nothing loaded.
    fn ready() -> Self {
        let mut table = Table::new(None);
        table.sent();
        table.prove();
        let launch = table.request("LAUNCH");
        table.platform(launch, &status(PLAYER));
        assert!(matches!(table.events()[0], Event::Ready { .. }));
        table.sent();
        table
    }

    /// Playing item 1.
    fn playing() -> Self {
        let mut table = Table::ready();
        table.session.command(Command::Load(item(1)), table.now);
        let load = table.request("LOAD");
        table.media(load, 11, "PLAYING", "");
        assert!(table.events().contains(&Event::Accepted(1)));
        table
    }

    fn prove(&mut self) {
        let proof = Proof::new(&NONCE, &self.peer).message();
        self.hear(
            "receiver-0",
            super::device_auth::NAMESPACE,
            Payload::Binary(proof),
        );
    }

    fn hear(&mut self, source: &str, namespace: &str, payload: Payload) {
        let message = Message {
            source: source.into(),
            destination: "sender-0".into(),
            namespace: namespace.into(),
            payload,
        };
        self.session.received(&message.frame(), self.now);
    }

    fn text(&mut self, source: &str, namespace: &str, text: String) {
        self.hear(source, namespace, Payload::Text(text));
    }

    fn platform(&mut self, request: i64, fields: &str) {
        self.text(
            "receiver-0",
            PLATFORM,
            format!("{{\"requestId\":{request},{fields}}}"),
        );
    }

    /// A MEDIA_STATUS about media session `id`, with `more` in its entry.
    fn media(&mut self, request: i64, id: i64, state: &str, more: &str) {
        self.text(
            "player-1",
            MEDIA,
            format!(
                "{{\"requestId\":{request},\"type\":\"MEDIA_STATUS\",\"status\":[{{\
                 \"mediaSessionId\":{id},\"playerState\":\"{state}\"{more}}}]}}"
            ),
        );
    }

    fn sent(&mut self) -> Vec<Message> {
        let mut unframer = Unframer::default();
        unframer.push(&self.session.take_output());
        std::iter::from_fn(|| unframer.next().unwrap()).collect()
    }

    fn sent_types(&mut self) -> Vec<String> {
        self.sent().iter().map(kind_of).collect()
    }

    /// The id of the one `kind` request just sent.
    fn request(&mut self, kind: &str) -> i64 {
        let sent = self.sent();
        let request = sent
            .iter()
            .find(|message| kind_of(message) == kind)
            .unwrap_or_else(|| panic!("no {kind} in {sent:?}"));
        match body(request).get("requestId") {
            Some(Value::Int(id)) => *id,
            other => panic!("{other:?}"),
        }
    }

    fn events(&mut self) -> Vec<Event> {
        std::iter::from_fn(|| self.session.next_event()).collect()
    }

    fn end(&mut self) -> Option<End> {
        self.events().into_iter().find_map(|event| match event {
            Event::Ended(end) => Some(end),
            _ => None,
        })
    }

    /// Lets time pass the way the agent does: from deadline to deadline.
    fn wait(&mut self, millis: Millis) {
        let until = self.now + millis;
        while self.session.deadline() <= until && !self.session.is_over() {
            self.now = self.now.max(self.session.deadline());
            self.session.tick(self.now);
        }
        self.now = until;
    }

    /// Lets time pass with a receiver that answers its pings.
    fn wait_alive(&mut self, millis: Millis) {
        for _ in 0..millis / 1000 {
            self.wait(1000);
            self.text("receiver-0", HEARTBEAT, "{\"type\":\"PONG\"}".into());
        }
    }
}

fn body(message: &Message) -> Value {
    match &message.payload {
        Payload::Text(text) => json::parse(text).unwrap(),
        Payload::Binary(_) => Value::Null,
    }
}

fn kind_of(message: &Message) -> String {
    body(message)
        .get("type")
        .and_then(Value::as_str)
        .unwrap_or("proof")
        .to_owned()
}

fn item(id: u64) -> Item {
    Item {
        id,
        url: format!("http://phone.test/{id}"),
        content_type: "audio/flac".into(),
        ..Item::default()
    }
}

fn load(id: u64) -> Command {
    Command::Load(item(id))
}

fn at(state: Playback, position: Millis) -> Event {
    Event::Playback {
        state,
        position,
        duration: None,
    }
}

// Before it is believed.

#[test]
fn nothing_but_the_question_is_said_before_the_proof() {
    let mut table = Table::new(None);
    assert_eq!(table.sent_types(), ["proof"]);
    for command in [
        load(1),
        Command::Play,
        Command::SetVolume(1.0),
        Command::Refresh,
    ] {
        table.session.command(command, 0);
    }
    table.wait(9_000);
    assert_eq!(table.sent_types(), [""; 0]);
    table.prove();
    assert_eq!(table.sent_types(), ["CONNECT", "LAUNCH"]);
}

#[test]
fn a_receiver_that_says_anything_else_first_is_refused() {
    let no_proof = Some(End::Refused(Refused::NoProof));
    for (namespace, payload) in [
        (PLATFORM, Payload::Text(format!("{{{}}}", status(PLAYER)))),
        (HEARTBEAT, Payload::Text("{\"type\":\"PING\"}".into())),
        (super::device_auth::NAMESPACE, Payload::Text("{}".into())),
        (super::device_auth::NAMESPACE, Payload::Binary(vec![])),
    ] {
        let mut table = Table::new(None);
        table.sent();
        table.hear("receiver-0", namespace, payload);
        assert_eq!(table.end(), no_proof);
        assert_eq!(table.sent_types(), [""; 0]);
    }
    // Not even a message.
    let mut table = Table::new(None);
    table.session.received(b"HTTP/1.1 200 OK\r\n\r\n", 0);
    assert_eq!(table.end(), no_proof);
    // Nor does silence pass.
    let mut table = Table::new(None);
    table.wait(10_000);
    assert_eq!(table.end(), no_proof);
}

#[test]
fn a_different_device_under_a_known_name_is_told_nothing() {
    let mut table = Table::new(Some("00".repeat(32)));
    table.sent();
    table.prove();
    assert_eq!(table.end(), Some(End::Changed));
    assert_eq!(table.sent_types(), [""; 0]);
}

#[test]
fn the_same_device_is_recognised() {
    let mut first = Table::new(None);
    first.prove();
    let launch = first.request("LAUNCH");
    first.platform(launch, &status(PLAYER));
    let Event::Ready { fingerprint } = first.events().remove(0) else {
        panic!("not ready");
    };
    let mut again = Table::new(Some(fingerprint));
    again.prove();
    assert!(!again.session.is_over());
}

// Starting the player.

#[test]
fn a_player_that_is_already_there_is_not_ours_until_the_launch_is_answered() {
    let mut table = Table::new(None);
    table.sent();
    table.prove();
    let launch = table.request("LAUNCH");
    table.platform(0, &status(PLAYER));
    assert!(!table
        .events()
        .iter()
        .any(|e| matches!(e, Event::Ready { .. })));
    // Answered while the player still starts, listed a moment later.
    table.platform(launch, &status(""));
    table.platform(0, &status(PLAYER));
    assert!(matches!(table.events().last(), Some(Event::Volume { .. })));
    assert_eq!(table.sent_types(), ["CONNECT"]);
}

#[test]
fn a_player_without_an_address_is_none() {
    let mut table = Table::new(None);
    table.sent();
    table.prove();
    let launch = table.request("LAUNCH");
    for app in [
        "{\"appId\":\"CC1AD845\",\"transportId\":\"\",\"sessionId\":\"s\"}",
        "{\"appId\":\"CC1AD845\",\"transportId\":\"t\"}",
        "{\"appId\":\"OTHER\",\"transportId\":\"t\",\"sessionId\":\"s\"}",
    ] {
        table.platform(launch, &status(app));
    }
    assert!(!table
        .events()
        .iter()
        .any(|e| matches!(e, Event::Ready { .. })));
    table.wait_alive(29_000);
    assert_eq!(table.end(), None);
    table.wait_alive(2_000);
    assert_eq!(table.end(), Some(End::NoPlayer));
}

#[test]
fn a_refused_launch_ends_at_once() {
    let mut table = Table::new(None);
    table.sent();
    table.prove();
    let launch = table.request("LAUNCH");
    table.platform(launch + 1, "\"type\":\"LAUNCH_ERROR\"");
    assert_eq!(table.end(), None);
    table.platform(launch, "\"type\":\"LAUNCH_ERROR\"");
    assert_eq!(table.end(), Some(End::NoPlayer));
}

// Playing.

#[test]
fn a_load_says_everything_the_receiver_shows() {
    let mut table = Table::ready();
    let item = Item {
        title: Some("Dire \"non\"\n".into()),
        artist: Some("Björk".into()),
        album: Some("A\\B".into()),
        artwork: Some("http://phone.test/cover".into()),
        duration: Some(61_500),
        ..item(1)
    };
    table.session.command(Command::Load(item), 0);
    let sent = table.sent();
    assert_eq!(sent[0].destination, "player-1");
    let Payload::Text(text) = &sent[0].payload else {
        panic!()
    };
    assert_eq!(
        text,
        "{\"requestId\":2,\"type\":\"LOAD\",\"autoplay\":true,\"currentTime\":0,\
         \"media\":{\"contentId\":\"http://phone.test/1\",\"contentType\":\"audio/flac\",\
         \"streamType\":\"BUFFERED\",\"duration\":61.5,\"metadata\":{\"metadataType\":3,\
         \"title\":\"Dire \\\"non\\\"\\u000a\",\"artist\":\"Björk\",\"albumName\":\"A\\\\B\",\
         \"images\":[{\"url\":\"http://phone.test/cover\"}]}}}"
    );
}

#[test]
fn a_load_with_nothing_to_show_says_nothing_about_the_track() {
    let mut table = Table::ready();
    table.session.command(load(1), 0);
    let sent = table.sent();
    let Payload::Text(text) = &sent[0].payload else {
        panic!()
    };
    assert_eq!(
        text,
        "{\"requestId\":2,\"type\":\"LOAD\",\"autoplay\":true,\"currentTime\":0,\
         \"media\":{\"contentId\":\"http://phone.test/1\",\"contentType\":\"audio/flac\",\
         \"streamType\":\"BUFFERED\"}}"
    );
}

#[test]
fn playback_follows_the_receiver() {
    let mut table = Table::playing();
    table.media(
        0,
        11,
        "PLAYING",
        ",\"currentTime\":3.25,\"media\":{\"duration\":200}",
    );
    table.media(0, 11, "PAUSED", ",\"currentTime\":4");
    table.media(0, 11, "BUFFERING", ",\"currentTime\":4");
    let with = |state, position| Event::Playback {
        state,
        position,
        duration: Some(200_000),
    };
    assert_eq!(
        table.events(),
        [
            with(Playback::Playing, 3_250),
            with(Playback::Paused, 4_000),
            with(Playback::Loading, 4_000),
        ]
    );
}

#[test]
fn commands_name_the_media_they_are_for() {
    let mut table = Table::playing();
    for command in [Command::Pause, Command::Play, Command::Seek(1_500)] {
        table.session.command(command, 0);
    }
    let sent = table.sent();
    assert_eq!(
        sent.iter().map(kind_of).collect::<Vec<_>>(),
        ["PAUSE", "PLAY", "SEEK"]
    );
    for message in &sent {
        assert_eq!(body(message).get("mediaSessionId"), Some(&Value::Int(11)));
    }
    assert_eq!(body(&sent[2]).get("currentTime"), Some(&Value::Float(1.5)));
}

#[test]
fn two_tracks_in_a_row_are_loaded_one_after_the_other() {
    let mut table = Table::ready();
    table.session.command(load(1), 0);
    let first = table.request("LOAD");
    table.session.command(load(2), 0);
    table.session.command(load(3), 0);
    // Only the last one is worth loading, once the first has settled.
    assert_eq!(table.sent_types(), [""; 0]);
    assert!(table.events().contains(&Event::Rejected(2)));
    table.media(first, 11, "PLAYING", "");
    assert!(table.events().contains(&Event::Accepted(1)));
    let third = table.request("LOAD");
    table.media(third, 12, "PLAYING", ",\"currentTime\":0");
    let events = table.events();
    assert_eq!(events, [Event::Accepted(3), at(Playback::Playing, 0)]);
}

#[test]
fn replacing_a_track_is_not_an_interruption() {
    let mut table = Table::playing();
    table.session.command(load(2), 0);
    let request = table.request("LOAD");
    table.events();
    table.media(0, 11, "IDLE", ",\"idleReason\":\"INTERRUPTED\"");
    // The receiver says it is on its way before it says it is there.
    let ours = ",\"media\":{\"contentId\":\"http://phone.test/2\"}";
    table.media(0, 12, "IDLE", ours);
    assert_eq!(table.events(), []);
    table.media(0, 12, "BUFFERING", "");
    assert_eq!(
        table.events(),
        [Event::Accepted(2), at(Playback::Loading, 0)]
    );
    table.media(request, 12, "PLAYING", ",\"currentTime\":1");
    assert_eq!(table.events(), [at(Playback::Playing, 1_000)]);
}

#[test]
fn a_track_the_receiver_cannot_play_leaves_the_session_up() {
    let mut table = Table::playing();
    for kind in ["LOAD_FAILED", "LOAD_CANCELLED", "INVALID_REQUEST"] {
        table.session.command(load(2), 0);
        let request = table.request("LOAD");
        table.events();
        table.text(
            "player-1",
            MEDIA,
            format!("{{\"requestId\":{request},\"type\":\"{kind}\"}}"),
        );
        assert_eq!(table.events()[0], Event::Rejected(2));
        // What it does now is asked, not guessed.
        assert_eq!(table.sent_types(), ["GET_STATUS"]);
    }
    table.media(0, 11, "PLAYING", ",\"currentTime\":9");
    assert_eq!(table.events(), [at(Playback::Playing, 9_000)]);
}

#[test]
fn a_track_that_breaks_half_way_is_reported() {
    let mut table = Table::playing();
    table.media(0, 11, "PLAYING", ",\"currentTime\":30");
    table.events();
    table.media(0, 11, "IDLE", ",\"idleReason\":\"ERROR\",\"currentTime\":0");
    assert_eq!(
        table.events(),
        [Event::Rejected(1), at(Playback::Paused, 30_000)]
    );
}

#[test]
fn a_finished_track_can_be_played_again() {
    let mut table = Table::playing();
    table.media(0, 11, "IDLE", ",\"idleReason\":\"FINISHED\"");
    assert_eq!(table.events(), [at(Playback::Finished, 0)]);
    // Said twice, as receivers do: it finished once.
    table.media(0, 11, "IDLE", ",\"idleReason\":\"FINISHED\"");
    assert_eq!(table.events(), []);
    // Repeating a track is a seek to its start, then a play.
    table.session.command(Command::Seek(0), 0);
    table.session.command(Command::Play, 0);
    assert_eq!(table.sent_types(), ["LOAD"]);
}

#[test]
fn a_track_stopped_from_the_device_resumes_where_it_was() {
    let mut table = Table::playing();
    table.media(0, 11, "PLAYING", ",\"currentTime\":42");
    table.media(
        0,
        11,
        "IDLE",
        ",\"idleReason\":\"CANCELLED\",\"currentTime\":0",
    );
    assert_eq!(table.events().last(), Some(&at(Playback::Paused, 42_000)));
    table.session.command(Command::Pause, 0);
    assert_eq!(table.sent_types(), [""; 0]);
    table.session.command(Command::Play, 0);
    let sent = table.sent();
    assert_eq!(body(&sent[0]).get("currentTime"), Some(&Value::Int(42)));
}

#[test]
fn clearing_stops_the_music_and_keeps_the_session() {
    let mut table = Table::playing();
    table.session.command(Command::Clear, 0);
    assert_eq!(table.sent_types(), ["STOP"]);
    table.media(0, 11, "IDLE", ",\"idleReason\":\"CANCELLED\"");
    assert_eq!(table.events(), []);
    assert!(!table.session.is_over());
    // Also when it comes while a track is still loading.
    table.session.command(load(2), 0);
    let request = table.request("LOAD");
    table.session.command(Command::Clear, 0);
    assert_eq!(table.sent_types(), [""; 0]);
    table.media(request, 12, "PLAYING", "");
    assert_eq!(table.sent_types(), ["STOP"]);
}

// Sharing the device with others.

#[test]
fn somebody_else_starting_something_ends_the_session() {
    let theirs = ",\"media\":{\"contentId\":\"http://elsewhere.test\"}";
    let mut table = Table::playing();
    table.media(0, 12, "PLAYING", theirs);
    assert_eq!(table.end(), Some(End::TakenOver));

    let mut table = Table::playing();
    table.media(0, 11, "IDLE", ",\"idleReason\":\"INTERRUPTED\"");
    assert_eq!(table.end(), Some(End::TakenOver));

    for apps in [
        "",
        "{\"appId\":\"OTHER\",\"transportId\":\"x\",\"sessionId\":\"y\"}",
        "{\"appId\":\"CC1AD845\",\"transportId\":\"player-2\",\"sessionId\":\"s-2\"}",
    ] {
        let mut table = Table::playing();
        table.platform(0, &status(apps));
        assert_eq!(table.end(), Some(End::TakenOver));
    }
}

#[test]
fn only_the_player_speaks_for_the_media() {
    let mut table = Table::playing();
    table.text(
        "someone-else",
        MEDIA,
        "{\"type\":\"MEDIA_STATUS\",\"status\":[{\"mediaSessionId\":11,\
         \"playerState\":\"IDLE\",\"idleReason\":\"FINISHED\"}]}"
            .into(),
    );
    table.text("someone-else", PLATFORM, format!("{{{}}}", status("")));
    table.text("someone-else", CONNECTION, "{\"type\":\"CLOSE\"}".into());
    assert_eq!(table.events(), []);
}

#[test]
fn nonsense_after_the_proof_is_ignored() {
    let mut table = Table::playing();
    for text in [
        "not json",
        "[]",
        "{}",
        "{\"type\":7}",
        "{\"type\":\"MEDIA_STATUS\"}",
        "{\"type\":\"MEDIA_STATUS\",\"status\":[1,{},{\"mediaSessionId\":\"x\"}]}",
        "{\"type\":\"MEDIA_STATUS\",\"status\":[{\"mediaSessionId\":11}]}",
        "{\"type\":\"MEDIA_STATUS\",\"status\":[{\"mediaSessionId\":11,\"playerState\":\"NEW\"}]}",
    ] {
        table.text("player-1", MEDIA, text.into());
        table.text("receiver-0", PLATFORM, text.into());
    }
    assert_eq!(table.events(), []);
    for time in ["1e999", "-5", "\"3\""] {
        table.media(0, 11, "PLAYING", &format!(",\"currentTime\":{time}"));
        assert_eq!(table.events(), [at(Playback::Playing, 0)], "{time}");
    }
}

// Volume.

#[test]
fn the_volume_is_the_device_s_own() {
    let mut table = Table::ready();
    table.platform(
        0,
        &status(PLAYER)
            .replace("attenuation", "fixed")
            .replace("0.5", "1"),
    );
    assert_eq!(
        table.events(),
        [Event::Volume {
            level: 1.0,
            muted: false,
            controllable: false
        }]
    );
    table.session.command(Command::SetVolume(7.0), 0);
    table.session.command(Command::SetVolume(f64::NAN), 0);
    table.session.command(Command::SetMuted(true), 0);
    let sent = table.sent();
    assert_eq!(sent.len(), 2);
    assert!(sent.iter().all(|m| m.destination == "receiver-0"));
    assert_eq!(
        body(&sent[0]).get("volume").and_then(|v| v.get("level")),
        Some(&Value::Int(1))
    );
}

// Time.

#[test]
fn a_silent_receiver_is_gone() {
    let mut table = Table::playing();
    table.wait_alive(60_000);
    assert_eq!(table.end(), None);
    table.wait(16_000);
    assert_eq!(table.end(), Some(End::Lost));
}

#[test]
fn a_phone_that_slept_does_not_blame_the_receiver() {
    let mut table = Table::playing();
    table.sent();
    table.now += 10 * 60 * 1000;
    table.session.tick(table.now);
    assert_eq!(table.end(), None);
    assert!(table.sent_types().contains(&"PING".to_owned()));
    // It does have to answer now.
    table.wait(16_000);
    assert_eq!(table.end(), Some(End::Lost));
}

#[test]
fn a_playing_receiver_is_asked_now_and_then_a_paused_one_is_not() {
    let mut table = Table::playing();
    table.sent();
    table.wait_alive(60_000);
    let asked = |types: Vec<String>| types.iter().filter(|t| *t == "GET_STATUS").count();
    assert!((5..=6).contains(&asked(table.sent_types())));
    table.media(0, 11, "PAUSED", "");
    table.wait_alive(60_000);
    assert_eq!(asked(table.sent_types()), 0);
}

#[test]
fn a_load_that_is_never_answered_ends_the_session() {
    let mut table = Table::ready();
    table.session.command(load(1), 0);
    table.wait_alive(44_000);
    assert_eq!(table.end(), None);
    table.wait_alive(2_000);
    assert_eq!(table.end(), Some(End::Lost));
}

#[test]
fn pings_are_answered() {
    let mut table = Table::ready();
    table.text("receiver-0", HEARTBEAT, "{\"type\":\"PING\"}".into());
    assert_eq!(table.sent_types(), ["PONG"]);
}

// Leaving.

#[test]
fn leaving_stops_the_player_first() {
    let mut table = Table::playing();
    table.session.command(Command::Leave, 0);
    let sent = table.sent();
    assert_eq!(kind_of(&sent[0]), "STOP");
    assert_eq!(
        body(&sent[0]).get("sessionId"),
        Some(&Value::String("s-1".into()))
    );
    assert!(!table.session.is_over());
    table.platform(0, &status(""));
    assert_eq!(table.end(), Some(End::Left));

    // A receiver that doesn't answer isn't waited for long.
    let mut table = Table::playing();
    table.session.command(Command::Leave, 0);
    table.wait(2_000);
    assert_eq!(table.end(), Some(End::Left));
}

#[test]
fn leaving_before_the_proof_says_nothing() {
    let mut table = Table::new(None);
    table.sent();
    table.session.command(Command::Leave, 0);
    assert_eq!(table.end(), Some(End::Left));
    table.prove();
    assert_eq!(table.sent_types(), [""; 0]);
}

// Asked for while a track is still on its way.

#[test]
fn pausing_and_seeking_during_a_load_are_not_lost() {
    let mut table = Table::playing();
    table.session.command(load(2), 0);
    let request = table.request("LOAD");
    table.session.command(Command::Seek(7_000), 0);
    table.session.command(Command::Pause, 0);
    assert_eq!(table.sent_types(), [""; 0]);
    table.media(request, 12, "PLAYING", "");
    let sent = table.sent();
    assert_eq!(
        sent.iter().map(kind_of).collect::<Vec<_>>(),
        ["PAUSE", "SEEK"]
    );
    assert_eq!(body(&sent[1]).get("mediaSessionId"), Some(&Value::Int(12)));

    // Changing one's mind leaves nothing to say.
    table.session.command(load(3), 0);
    let request = table.request("LOAD");
    table.session.command(Command::Pause, 0);
    table.session.command(Command::Play, 0);
    table.media(request, 13, "PLAYING", "");
    assert_eq!(table.sent_types(), [""; 0]);
}

#[test]
fn a_track_waiting_for_its_turn_takes_the_latest_wish() {
    let mut table = Table::ready();
    table.session.command(load(1), 0);
    let first = table.request("LOAD");
    table.session.command(load(2), 0);
    table.session.command(Command::Pause, 0);
    table.session.command(Command::Seek(3_000), 0);
    table.media(first, 11, "PLAYING", "");
    let sent = table.sent();
    assert_eq!(sent.len(), 1);
    let load = body(&sent[0]);
    assert_eq!(load.get("autoplay"), Some(&Value::Bool(false)));
    assert_eq!(load.get("currentTime"), Some(&Value::Int(3)));
}

#[test]
fn a_track_taken_over_while_paused_waits_for_play() {
    let mut table = Table::ready();
    let paused = Item {
        paused: true,
        position: 30_000,
        ..item(1)
    };
    table.session.command(Command::Load(paused), 0);
    let request = table.request("LOAD");
    table.media(request, 11, "PAUSED", ",\"currentTime\":30");
    assert_eq!(table.events().last(), Some(&at(Playback::Paused, 30_000)));
    assert_eq!(table.sent_types(), [""; 0]);
    // Moving within a stopped track doesn't start it either.
    table.media(0, 11, "IDLE", ",\"idleReason\":\"CANCELLED\"");
    table.session.command(Command::Seek(5_000), 0);
    let sent = table.sent();
    assert_eq!(body(&sent[0]).get("autoplay"), Some(&Value::Bool(false)));
}
