//! The desk with a network, a phone and a device the test plays, and with
//! ones that do anything in any order.

use super::agent::{Over, Report, Track};
use super::desk::*;
use super::session::{Command, End, Event, Playback};

const TV: &str = "tv";
const KITCHEN: &str = "kitchen";
const UNKNOWN: &str = "x";

fn device(id: &str) -> Device {
    Device {
        id: id.into(),
        name: id.to_uppercase(),
        address: "192.0.2.2:8009".parse().unwrap(),
    }
}

fn answer(id: &str) -> Answer {
    Answer {
        service: format!("Chromecast-{id}"),
        host: "192.0.2.2".into(),
        port: 8009,
        id: Some(id.into()),
        name: Some(id.to_uppercase()),
        model: Some("Chromecast".into()),
    }
}

fn playing(track: &str, position: u64) -> Phone {
    Phone {
        uri: Some(track.into()),
        is_castable: !track.starts_with('/'),
        is_playing: true,
        is_completed: false,
        position,
    }
}

fn paused(track: &str, position: u64) -> Phone {
    Phone {
        is_playing: false,
        ..playing(track, position)
    }
}

fn offer(track: &str) -> Offer {
    Offer {
        url: format!("https://music.example/{track}?token=secret"),
        content_type: "audio/mpeg".into(),
        title: Some(track.into()),
        artist: Some("Artist".into()),
        album: Some("Album".into()),
        artwork: Some("https://music.example/cover?token=secret".into()),
        duration: Some(180_000),
        may_show: false,
    }
}

fn volume(level: f64, controllable: bool) -> Event {
    Event::Volume {
        level,
        muted: false,
        controllable,
    }
}

fn at(state: Playback, position: u64) -> Event {
    Event::Playback {
        state,
        position,
        duration: Some(180_000),
    }
}

/// The desk, and what came of its steps.
#[derive(Default)]
struct Table {
    desk: Desk,
    view: View,
    doing: Doing,
    /// The steps since [Table::new], but for what is shown.
    steps: Vec<Step>,
    /// The latest question or session, by number.
    connection: u64,
    search: u64,
    handoff: u64,
}

impl Table {
    fn on(&mut self, act: impl FnOnce(&mut Desk)) -> Vec<Step> {
        act(&mut self.desk);
        let steps = self.desk.take_steps();
        for step in &steps {
            match step {
                Step::Show(view) => self.view = view.clone(),
                Step::ShowPlayback(doing) => self.doing = *doing,
                Step::AskNetwork(search) => self.search = *search,
                Step::ReadPin { connection, .. } | Step::Remember { connection, .. } => {
                    self.connection = *connection;
                }
                Step::Resolve { handoff } => self.handoff = *handoff,
                _ => {}
            }
        }
        let asked = |step: &Step| !matches!(step, Step::Show(_) | Step::ShowPlayback(_));
        self.steps
            .extend(steps.iter().filter(|s| asked(s)).cloned());
        steps
    }

    /// What was asked for since the last time.
    fn asked(&mut self) -> Vec<Step> {
        std::mem::take(&mut self.steps)
    }

    fn hears(&mut self, event: Event) -> Vec<Step> {
        let connection = self.connection;
        self.on(|desk| desk.heard(connection, Report::Event(event)))
    }

    fn over(&mut self, over: Over) -> Vec<Step> {
        let connection = self.connection;
        self.on(|desk| desk.heard(connection, Report::Over(over)))
    }

    /// The devices are found.
    fn found() -> Self {
        let mut table = Table::default();
        table.on(Desk::start_discovery);
        let search = table.search;
        table.on(|desk| desk.network(search, true));
        table.on(|desk| desk.found(answer(TV)));
        table.on(|desk| desk.found(answer(KITCHEN)));
        table
    }

    /// One is picked, which hasn't answered yet.
    fn pick(&mut self, id: &str, known: Option<&str>) {
        self.on(|desk| desk.connect(id));
        let connection = self.connection;
        self.on(|desk| desk.pin(connection, known.map(Into::into)));
        self.asked();
    }

    /// It proved itself, and the phone is told so.
    fn connected(phone: &Phone) -> Self {
        let mut table = Self::found();
        table.pick(TV, Some("abc"));
        table.hears(Event::Ready {
            fingerprint: "abc".into(),
        });
        table.on(|desk| desk.phone(phone));
        table
    }

    fn resolve(&mut self, track: &str) -> Vec<Step> {
        let handoff = self.handoff;
        self.on(|desk| desk.resolved(handoff, offer(track)))
    }

    /// The device plays `a`, and is 40 seconds in.
    fn casting() -> Self {
        let mut table = Self::connected(&playing("a", 0));
        table.resolve("a");
        table.hears(Event::Accepted(table.handoff));
        table.hears(at(Playback::Playing, 40_000));
        assert!(table.view.is_casting);
        table.asked();
        table
    }
}

fn loads(steps: &[Step]) -> Vec<&Track> {
    let mut loads = Vec::new();
    for step in steps {
        if let Step::Load(track) = step {
            loads.push(track);
        }
    }
    loads
}

fn tell(command: Command) -> Step {
    Step::Tell(command)
}

// Finding devices.

#[test]
fn devices_are_listed_as_they_answer() {
    let mut table = Table::found();
    assert_eq!(table.view.stage, Stage::Discovering);
    assert_eq!(table.view.devices, [device(TV), device(KITCHEN)]);
    // One search at a time.
    assert_eq!(table.on(Desk::start_discovery), []);

    table.asked();
    table.on(Desk::stop_discovery);
    assert_eq!(table.asked(), [Step::StopSearch]);
    assert_eq!(table.view.stage, Stage::Idle);
    assert_eq!(table.view.devices.len(), 2);
}

#[test]
fn what_answers_is_named_as_well_as_can_be() {
    let named = |answer: Answer| {
        let mut table = Table::default();
        table.on(Desk::start_discovery);
        let search = table.search;
        table.on(|desk| desk.network(search, true));
        table.on(|desk| desk.found(answer));
        let device = table.view.devices.pop();
        device.map(|device| (device.id, device.name))
    };
    let pair = |id: &str, name: &str| Some((id.into(), name.into()));
    let blank = Some("  ".to_owned());
    assert_eq!(named(answer(TV)), pair(TV, "TV"));
    let unnamed = Answer {
        name: blank.clone(),
        ..answer(TV)
    };
    assert_eq!(named(unnamed.clone()), pair(TV, "Chromecast"));
    let bare = Answer {
        id: blank,
        model: None,
        ..unnamed
    };
    assert_eq!(named(bare), pair("Chromecast-tv", "Chromecast-tv"));
    for host in ["", "tv.local", "2001:db8::1", "192.0.2", "192.0.2.999"] {
        let host = host.into();
        assert_eq!(named(Answer { host, ..answer(TV) }), None);
    }
}

#[test]
fn a_device_that_moved_is_listed_once() {
    let mut table = Table::found();
    table.on(|desk| {
        desk.found(Answer {
            host: "192.0.2.9".into(),
            ..answer(TV)
        });
    });
    assert_eq!(table.view.devices.len(), 2);
    assert_eq!(table.view.devices[0].address.ip().octets()[3], 9);
}

#[test]
fn a_search_that_fails_says_so_and_can_be_tried_again() {
    let mut table = Table::found();
    table.on(Desk::search_failed);
    assert_eq!(table.view.stage, Stage::Error);
    assert_eq!(table.view.notice, Some(Notice::SearchFailed));

    table.on(Desk::start_discovery);
    assert_eq!(table.view.stage, Stage::Discovering);
    assert_eq!(table.view.notice, None);
}

#[test]
fn nothing_is_searched_without_access_to_the_network() {
    let mut table = Table::default();
    table.on(Desk::start_discovery);
    let search = table.search;
    table.on(|desk| desk.network(search, false));
    assert_eq!(table.asked(), [Step::AskNetwork(search)]);
    assert_eq!(table.view.notice, Some(Notice::LocalNetworkOff));
}

#[test]
fn a_list_closed_while_access_is_asked_for_starts_no_search() {
    let mut table = Table::default();
    table.on(Desk::start_discovery);
    let search = table.search;
    table.on(Desk::stop_discovery);
    table.asked();
    table.on(|desk| desk.network(search, true));
    assert_eq!(table.asked(), []);
    assert_eq!(table.view.stage, Stage::Idle);
}

// Connecting.

#[test]
fn a_device_is_given_nothing_before_it_proved_itself() {
    let mut table = Table::found();
    table.pick(TV, None);
    assert_eq!(table.view.stage, Stage::Connecting);
    table.on(|desk| desk.phone(&playing("a", 0)));
    table.on(|desk| desk.set_paused(false));
    assert_eq!(table.asked(), [tell(Command::Play)]); // Which is dropped there.
}

#[test]
fn it_is_remembered_the_first_time() {
    let mut table = Table::found();
    table.on(|desk| desk.connect(TV));
    let connection = table.connection;
    table.asked();
    table.on(|desk| desk.pin(connection, None));
    let address = "192.0.2.2:8009".parse().unwrap();
    let known = None;
    let open = Step::Open {
        connection,
        address,
        known,
    };
    assert_eq!(table.asked(), [open]);
    table.hears(Event::Ready {
        fingerprint: "AB:CD".into(),
    });
    assert_eq!(table.view.stage, Stage::Connecting);
    let remember = Step::Remember {
        connection,
        device: TV.into(),
        fingerprint: "abcd".into(),
    };
    assert_eq!(table.asked(), [remember]);
    table.on(|desk| desk.remembered(connection, "abcd", Some("ab cd")));
    assert_eq!(table.view.stage, Stage::Connected);
    assert_eq!(table.view.device, Some(device(TV)));
}

#[test]
fn it_is_recognised_after() {
    let mut table = Table::found();
    table.on(|desk| desk.connect(TV));
    let connection = table.connection;
    let steps = table.on(|desk| desk.pin(connection, Some("AB:CD".into())));
    assert!(matches!(&steps[..], [Step::Open { known: Some(k), .. }] if k == "abcd"));
    table.hears(Event::Ready {
        fingerprint: "abcd".into(),
    });
    assert_eq!(table.view.stage, Stage::Connected);
}

#[test]
fn what_cannot_be_remembered_is_refused() {
    let mut table = Table::found();
    table.on(|desk| desk.connect(TV));
    let connection = table.connection;
    table.on(|desk| desk.pin_unreadable(connection));
    assert_eq!(table.view.notice, Some(Notice::CannotRemember));
    table.on(|desk| desk.pin(connection, None));
    let opens = |step: &Step| matches!(step, Step::Open { .. });
    assert!(!table.asked().iter().any(opens));

    // Remembered, and unreadable since.
    table.on(|desk| desk.connect(TV));
    let connection = table.connection;
    table.on(|desk| desk.pin(connection, Some(" : ".into())));
    assert_eq!(table.view.notice, Some(Notice::CannotRemember));

    for stored in [None, Some(""), Some("other")] {
        table.pick(TV, None);
        table.hears(Event::Ready {
            fingerprint: "abc".into(),
        });
        table.asked();
        let connection = table.connection;
        table.on(|desk| desk.remembered(connection, "abc", stored));
        assert_eq!(table.view.notice, Some(Notice::CannotRemember));
        assert_eq!(table.asked(), [Step::Close]);
    }
}

#[test]
fn why_it_did_not_work_is_said() {
    use super::device_auth::Refused;
    for (over, notice) in [
        (Over::Unreachable, Notice::Unreachable),
        (Over::NotLocal, Notice::Unreachable),
        (Over::NoRelay, Notice::Unreachable),
        (Over::Session(End::Lost), Notice::Unreachable),
        (
            Over::Session(End::Refused(Refused::NoProof)),
            Notice::NotGenuine,
        ),
        (Over::Session(End::Changed), Notice::ChangedDevice),
        (Over::Session(End::NoPlayer), Notice::NoPlayer),
    ] {
        let mut table = Table::found();
        table.pick(TV, None);
        table.over(over);
        assert_eq!(table.view.stage, Stage::Error);
        assert_eq!(table.view.notice, Some(notice), "{over:?}");
        // The list stays: that is where to try again.
        assert_eq!(table.view.devices.len(), 2);
    }
}

#[test]
fn the_reason_is_still_there_when_the_list_is_opened_again() {
    let mut table = Table::casting();
    table.over(Over::Session(End::TakenOver));
    table.on(Desk::start_discovery);
    assert_eq!(table.view.stage, Stage::Discovering);
    assert_eq!(table.view.notice, Some(Notice::StoppedElsewhere));
}

#[test]
fn a_device_nobody_found_is_not_reached() {
    let mut table = Table::found();
    table.asked();
    table.on(|desk| desk.connect(UNKNOWN));
    assert_eq!(table.view.notice, Some(Notice::Unreachable));
    assert_eq!(table.asked(), [Step::StopSearch]);
}

// Changing one's mind.

#[test]
fn cancelling_while_connecting_leaves_the_device() {
    let mut table = Table::found();
    table.pick(TV, None);
    table.on(Desk::disconnect);
    assert_eq!(table.asked(), [Step::Close]);
    assert_eq!(table.view.stage, Stage::Idle);

    // What it still says is nobody's business.
    let ready = Event::Ready {
        fingerprint: "abc".into(),
    };
    assert_eq!(table.hears(ready), []);
    assert_eq!(table.over(Over::Session(End::Lost)), []);
}

#[test]
fn cancelling_before_the_session_opened_opens_none() {
    let mut table = Table::found();
    table.on(|desk| desk.connect(TV));
    let connection = table.connection;
    table.on(Desk::disconnect);
    table.asked();
    table.on(|desk| desk.pin(connection, None));
    assert_eq!(table.asked(), []);
    assert_eq!(table.view.stage, Stage::Idle);
}

#[test]
fn picking_another_device_drops_the_first_one() {
    let mut table = Table::found();
    table.pick(TV, None);
    let first = table.connection;
    table.on(|desk| desk.connect(KITCHEN));
    assert_eq!(table.asked()[0], Step::Close);
    let ready = Event::Ready {
        fingerprint: "abc".into(),
    };
    assert_eq!(table.on(|desk| desk.heard(first, Report::Event(ready))), []);
    assert_eq!(table.view.device, Some(device(KITCHEN)));
}

#[test]
fn leaving_while_it_is_being_remembered_does_not_connect() {
    let mut table = Table::found();
    table.pick(TV, None);
    table.hears(Event::Ready {
        fingerprint: "abc".into(),
    });
    let connection = table.connection;
    table.on(Desk::disconnect);
    table.asked();
    assert_eq!(
        table.on(|desk| desk.remembered(connection, "abc", Some("abc"))),
        []
    );
}

// Taking over from the phone.

#[test]
fn it_goes_on_where_the_phone_was() {
    let mut table = Table::connected(&playing("a", 120_000));
    let steps = table.resolve("a");
    let load = loads(&steps)[0];
    assert_eq!((load.position, load.paused), (120_000, false));
    // The phone keeps playing until the device does.
    assert!(!table.view.is_casting);
    table.hears(Event::Accepted(table.handoff));
    assert!(table.view.is_casting);
    assert_eq!(table.doing.position, 120_000);
    assert_eq!(table.doing.state, Some(Playback::Loading));
}

#[test]
fn a_paused_or_finished_phone_hands_over_like_that() {
    let mut table = Table::connected(&paused("a", 30_000));
    let steps = table.resolve("a");
    assert_eq!(
        (loads(&steps)[0].position, loads(&steps)[0].paused),
        (30_000, true)
    );

    let over = Phone {
        is_completed: true,
        ..paused("a", 180_000)
    };
    let mut table = Table::connected(&over);
    let steps = table.resolve("a");
    assert_eq!(
        (loads(&steps)[0].position, loads(&steps)[0].paused),
        (0, true)
    );
}

#[test]
fn pausing_the_phone_meanwhile_holds_on_the_device() {
    let mut table = Table::connected(&playing("a", 0));
    table.on(|desk| desk.phone(&paused("a", 0)));
    assert!(loads(&table.resolve("a"))[0].paused);
    table.asked();
    // And once it is on its way.
    table.on(|desk| desk.phone(&playing("a", 0)));
    assert_eq!(table.asked(), [tell(Command::Play)]);
}

#[test]
fn a_device_that_will_not_play_leaves_the_phone_alone() {
    let mut table = Table::connected(&playing("a", 0));
    table.resolve("a");
    table.hears(Event::Rejected(table.handoff));
    assert_eq!(table.view.stage, Stage::Connected);
    assert!(!table.view.is_casting);
    assert_eq!(table.view.notice, Some(Notice::TrackNotPlayed));
}

#[test]
fn a_file_on_the_phone_is_not_cast_and_that_is_said() {
    let mut table = Table::connected(&playing("/music/f.mp3", 0));
    assert_eq!(table.view.stage, Stage::Connected);
    assert_eq!(table.view.notice, Some(Notice::LocalTrack));
    assert_eq!(table.asked(), [tell(Command::Clear)]);
    // The next one can be.
    table.on(|desk| desk.phone(&playing("a", 0)));
    table.resolve("a");
    assert_eq!(table.view.notice, None);
}

#[test]
fn a_server_that_will_not_give_the_track_is_said() {
    for (is_signed_out, notice) in [
        (true, Notice::SignInNeeded),
        (false, Notice::TrackUnavailable),
    ] {
        let mut table = Table::connected(&playing("a", 0));
        let handoff = table.handoff;
        table.on(|desk| desk.unresolved(handoff, is_signed_out));
        assert_eq!(table.view.notice, Some(notice));
        // Its address coming after all is too late.
        assert_eq!(table.resolve("a"), []);
    }
}

#[test]
fn what_is_playing_is_only_told_when_that_is_wanted() {
    let mut table = Table::connected(&playing("a", 0));
    let steps = table.resolve("a");
    let load = loads(&steps)[0];
    assert_eq!(
        (&load.title, &load.artist, &load.album, &load.artwork),
        (&None, &None, &None, &None)
    );
    assert_eq!(load.duration, Some(180_000));

    let handoff = table.handoff;
    let shown = Offer {
        may_show: true,
        ..offer("a")
    };
    let steps = table.on(|desk| desk.resolved(handoff, shown));
    assert_eq!(loads(&steps)[0].title.as_deref(), Some("a"));
    assert!(loads(&steps)[0].artwork.is_some());
}

// Following the queue.

#[test]
fn a_new_track_is_loaded_from_its_start() {
    let mut table = Table::casting();
    table.on(|desk| desk.phone(&playing("b", 40_000)));
    let handoff = table.handoff;
    assert_eq!(
        table.asked(),
        [tell(Command::Pause), Step::Resolve { handoff }]
    );
    let steps = table.resolve("b");
    assert_eq!(
        (loads(&steps)[0].position, loads(&steps)[0].paused),
        (0, false)
    );
    assert!(table.view.is_casting);
    assert_eq!(table.doing.state, Some(Playback::Loading));
    // Until it is there, the device still talks about the one before.
    assert_eq!(table.hears(at(Playback::Finished, 180_000)), []);
}

#[test]
fn the_same_track_said_again_is_not_loaded_again() {
    let mut table = Table::casting();
    assert_eq!(table.on(|desk| desk.phone(&playing("a", 41_000))), []);
    // The phone is silent while casting: that isn't a pause.
    assert_eq!(table.on(|desk| desk.phone(&paused("a", 41_000))), []);
}

#[test]
fn skipping_fast_loads_only_where_it_stopped() {
    let mut table = Table::casting();
    table.on(|desk| desk.phone(&playing("b", 0)));
    let skipped = table.handoff;
    table.on(|desk| desk.phone(&playing("c", 0)));
    assert_eq!(table.on(|desk| desk.resolved(skipped, offer("b"))), []);
    assert_eq!(table.on(|desk| desk.unresolved(skipped, true)), []);
    assert_eq!(loads(&table.resolve("c")).len(), 1);
    // And a late word about an older one changes nothing.
    assert_eq!(table.hears(Event::Rejected(skipped)), []);
    assert_eq!(table.hears(Event::Accepted(skipped)), []);
}

#[test]
fn a_pause_or_a_seek_while_a_track_is_fetched_is_not_lost() {
    let mut table = Table::casting();
    table.on(|desk| desk.phone(&playing("b", 0)));
    table.asked();
    table.on(|desk| desk.set_paused(true));
    table.on(|desk| desk.seek(9_000));
    assert_eq!(table.asked(), []);
    let steps = table.resolve("b");
    assert_eq!(
        (loads(&steps)[0].position, loads(&steps)[0].paused),
        (9_000, true)
    );
    // From here the agent sees to it.
    table.asked();
    table.on(|desk| desk.set_paused(false));
    assert_eq!(table.asked(), [tell(Command::Play)]);
}

#[test]
fn a_file_in_the_queue_stops_the_device_and_is_said() {
    let mut table = Table::casting();
    let steps = table.on(|desk| desk.phone(&playing("/f.mp3", 0)));
    // The other track's position isn't where this one goes on.
    assert!(
        matches!(&steps[..], [Step::Tell(Command::Clear), Step::ShowPlayback(idle), Step::Show(view)]
            if *idle == Doing::default() && !view.is_casting && view.notice == Some(Notice::LocalTrack))
    );
}

#[test]
fn an_emptied_queue_stops_the_device() {
    let mut table = Table::casting();
    table.on(|desk| desk.phone(&Phone::default()));
    assert_eq!(table.asked(), [tell(Command::Clear)]);
    assert_eq!(table.view.stage, Stage::Connected);
    assert!(!table.view.is_casting);
    assert_eq!(table.view.notice, None);
    assert_eq!(table.on(|desk| desk.phone(&Phone::default())), []);

    table.on(|desk| desk.phone(&playing("a", 0)));
    assert_eq!(loads(&table.resolve("a")).len(), 1);
}

// What the device says.

#[test]
fn commands_go_to_the_device_and_nowhere_without_one() {
    let all = |desk: &mut Desk| {
        desk.set_paused(true);
        desk.set_paused(false);
        desk.seek(5_000);
        desk.refresh();
    };
    assert_eq!(Table::default().on(all), []);
    let commands = [
        Command::Pause,
        Command::Play,
        Command::Seek(5_000),
        Command::Refresh,
    ];
    assert_eq!(Table::casting().on(all), commands.map(tell));
}

#[test]
fn where_it_left_off_is_not_forgotten_before_the_phone_knows() {
    for end in [
        Over::Session(End::Lost),
        Over::Session(End::TakenOver),
        Over::Unreachable,
    ] {
        let mut table = Table::casting();
        let steps = table.over(end);
        assert!(
            matches!(&steps[..], [Step::Close, Step::Show(view), Step::ShowPlayback(idle)]
                if view.device.is_none() && view.notice.is_some() && *idle == Doing::default()),
            "{steps:?}"
        );
    }
    let mut table = Table::casting();
    let steps = table.hears(Event::Rejected(table.handoff));
    assert!(matches!(&steps[..], [_, Step::Show(view), Step::ShowPlayback(_)] if !view.is_casting));
}

#[test]
fn its_volume_is_known_from_the_first_word_about_it() {
    let mut table = Table::found();
    table.pick(TV, Some("abc"));
    table.hears(volume(0.4, true));
    assert_eq!(table.view.volume, None);
    table.hears(Event::Ready {
        fingerprint: "abc".into(),
    });
    assert_eq!(table.view.volume.unwrap().level, 0.4);

    table.asked();
    table.on(|desk| desk.nudge_volume(true));
    table.on(|desk| desk.set_volume(3.0));
    table.on(|desk| desk.set_muted(true));
    assert_eq!(
        table.asked(),
        [
            tell(Command::SetVolume(0.5)),
            tell(Command::SetVolume(1.0)),
            tell(Command::SetMuted(true)),
        ]
    );
    table.on(Desk::disconnect);
    assert_eq!(table.view.volume, None);
}

#[test]
fn a_fixed_volume_is_left_alone() {
    let mut table = Table::casting();
    table.hears(volume(1.0, false));
    table.on(|desk| desk.set_volume(0.2));
    table.on(|desk| desk.nudge_volume(false));
    table.on(|desk| desk.set_muted(true));
    assert_eq!(table.asked(), []);
    assert!(table.view.is_casting);
}

#[test]
fn a_desk_that_broke_lets_go_of_everything() {
    let mut table = Table::casting();
    let (connection, handoff) = (table.connection, table.handoff);
    table.desk = Desk::after(&table.desk);
    let steps = table.on(|_| {});
    assert!(steps.contains(&Step::StopSearch) && steps.contains(&Step::Close));
    assert_eq!(table.view.stage, Stage::Error);
    assert_eq!(
        table.on(|desk| desk.heard(connection, Report::Event(Event::Accepted(handoff)))),
        []
    );
}

// Anything, in any order.

/// xorshift, enough to pick with.
struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: u64) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0 % sides
    }
}

/// What has to hold whatever happens. `CAST_RUNS` makes more of them.
#[test]
fn any_order_of_things_ends_well() {
    let runs = std::env::var("CAST_RUNS").map_or(3_000, |runs| runs.parse().unwrap());
    for seed in 1..=runs {
        run(seed);
    }
}

fn run(seed: u64) {
    let mut dice = Dice(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15));
    let mut table = Table::default();
    let tracks = ["a", "b", "c", "/f.mp3"];
    let mut phone = Phone::default();
    // What the world was asked for, and may still answer.
    let (mut searches, mut pins, mut kept, mut asked) = (vec![], vec![], vec![], vec![]);
    // The sessions there have been, and the one that is open.
    let mut sessions: Vec<u64> = vec![];
    let mut open: Option<u64> = None;
    let (mut searching, mut proven) = (false, false);
    let mut loaded = vec![];

    for turn in 0..60 {
        let session = match sessions.len() as u64 {
            0 => 0,
            n => sessions[dice.roll(n) as usize],
        };
        let steps = match dice.roll(24) {
            0 => table.on(Desk::start_discovery),
            1 => table.on(Desk::stop_discovery),
            2 | 3 => {
                let (search, yes) = (searches.pop().unwrap_or(u64::MAX), dice.roll(5) > 0);
                table.on(|desk| desk.network(search, yes))
            }
            4 if searching => table.on(|desk| desk.found(answer(TV))),
            5 if searching => table.on(Desk::search_failed),
            6 | 7 => table.on(|desk| desk.connect(TV)),
            8 | 9 if !pins.is_empty() => {
                let connection = pins.remove(dice.roll(pins.len() as u64) as usize);
                match dice.roll(6) {
                    0 => table.on(|desk| desk.pin_unreadable(connection)),
                    1 => table.on(|desk| desk.pin(connection, None)),
                    _ => table.on(|desk| desk.pin(connection, Some("abc".into()))),
                }
            }
            10 if !kept.is_empty() => {
                let connection = kept.pop().unwrap();
                let stored = (dice.roll(4) > 0).then_some("abc");
                table.on(|desk| desk.remembered(connection, "abc", stored))
            }
            11..=13 => {
                let event = match dice.roll(8) {
                    0..=2 if session == open.unwrap_or(0) && !proven => {
                        proven = true;
                        Event::Ready {
                            fingerprint: "abc".into(),
                        }
                    }
                    3 => volume(0.5, dice.roll(2) > 0),
                    4 => at(Playback::Playing, turn),
                    5 => at(Playback::Finished, turn),
                    6 => Event::Rejected(dice.roll(table.handoff + 1)),
                    _ => Event::Accepted(table.handoff.saturating_sub(dice.roll(2))),
                };
                table.on(|desk| desk.heard(session, Report::Event(event)))
            }
            14 if dice.roll(3) == 0 => {
                table.on(|desk| desk.heard(session, Report::Over(Over::Session(End::Lost))))
            }
            15 if dice.roll(3) == 0 => table.on(Desk::disconnect),
            16 | 17 if !asked.is_empty() => {
                let handoff = asked.remove(dice.roll(asked.len() as u64) as usize);
                match dice.roll(5) {
                    0 => table.on(|desk| desk.unresolved(handoff, true)),
                    _ => table.on(|desk| desk.resolved(handoff, offer("x"))),
                }
            }
            18 => table.on(|desk| desk.set_paused(turn % 2 == 0)),
            19 => table.on(|desk| desk.seek(turn)),
            20 => table.on(|desk| desk.nudge_volume(true)),
            _ => {
                let track = tracks[dice.roll(4) as usize];
                phone = match dice.roll(8) {
                    0 => Phone::default(),
                    1 | 2 => paused(track, turn),
                    _ => playing(track, turn),
                };
                table.on(|desk| desk.phone(&phone))
            }
        };

        for step in steps {
            match step {
                Step::AskNetwork(search) => searches.push(search),
                Step::Search => {
                    assert!(!searching, "{seed}: two searches");
                    searching = true;
                }
                Step::StopSearch => {
                    assert!(searching, "{seed}");
                    searching = false;
                }
                Step::ReadPin { connection, .. } => pins.push(connection),
                Step::Remember { connection, .. } => kept.push(connection),
                Step::Resolve { handoff } => asked.push(handoff),
                Step::Open { connection, .. } => {
                    assert_eq!(open, None, "{seed}: two sessions");
                    open = Some(connection);
                    sessions.push(connection);
                    proven = false;
                }
                Step::Close => assert!(open.take().is_some(), "{seed}"),
                Step::Load(track) => {
                    assert!(open.is_some() && proven, "{seed}: told too early");
                    assert!(track.title.is_none(), "{seed}");
                    assert!(!loaded.contains(&track.id), "{seed}: a name used twice");
                    loaded.push(track.id);
                }
                Step::Tell(_) => assert!(open.is_some(), "{seed}"),
                Step::Show(_) | Step::ShowPlayback(_) => {}
            }
        }
        // As Dart does it: on connecting, the phone is asked at once.
        if table.view.stage == Stage::Connected {
            for step in table.on(|desk| desk.phone(&phone)) {
                if let Step::Resolve { handoff } = step {
                    asked.push(handoff);
                }
            }
        }

        let view = &table.view;
        let is_connected = view.stage == Stage::Connected;
        assert!(!view.is_casting || is_connected, "{seed}");
        assert!(!is_connected || (open.is_some() && proven), "{seed}");
        assert!(!searching || view.stage == Stage::Discovering, "{seed}");
        assert!(view.is_casting || table.doing == Doing::default(), "{seed}");
        assert!(view.volume.is_none() || is_connected, "{seed}");
        if view.is_casting {
            let is_castable = phone.uri.is_some() && phone.is_castable;
            assert!(is_castable, "{seed}: silent for nothing");
        }
    }
    // And it can always be left.
    table.on(Desk::disconnect);
    assert_eq!(table.view.stage, Stage::Idle, "{seed}");
}
