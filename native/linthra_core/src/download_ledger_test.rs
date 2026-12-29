//! What the download ledger answers, one situation at a time. The order
//! things land in is left to `download_ledger_run_test`, which plays random
//! ones.

use crate::download_ledger::*;
use crate::download_state::DownloadStatus::{self, *};

fn t(text: &str) -> Text {
    text.encode_utf16().collect()
}

fn key(id: &str) -> Text {
    cache_key(Some(&t("jellyfin")), &t(id))
}

fn plex(id: &str) -> Text {
    cache_key(Some(&t("plex")), &t(id))
}

/// A 100 byte download from Jellyfin, last played at `accessed`.
fn download(id: &str, accessed: i64) -> Copy {
    Copy {
        track_id: t(id),
        file_name: Some(t(&format!("{id}.mp3"))),
        source: Some(t("jellyfin")),
        size_bytes: 100,
        cached_at: Some(0),
        last_accessed: Some(accessed),
        ..Copy::default()
    }
}

fn pre_cache(id: &str) -> Copy {
    Copy {
        preloaded: true,
        last_accessed: None,
        ..download(id, 0)
    }
}

fn plex_copy(id: &str, server: Option<&str>) -> Copy {
    Copy {
        source: Some(t("plex")),
        file_name: Some(t(&format!("plex_{}_{id}.mp3", server.unwrap_or("")))),
        origin: server.map(t),
        ..download(id, 0)
    }
}

fn on_plex(server: Option<&str>) -> Vec<Server> {
    vec![
        Server {
            source: t("plex"),
            binds: true,
            current: server.map(t),
        },
        Server {
            source: t("jellyfin"),
            binds: false,
            current: None,
        },
    ]
}

fn account(name: &str) -> Session {
    Session {
        account: Some(t(name)),
        ..Session::default()
    }
}

fn plex_session(server: &str) -> Session {
    Session {
        account: Some(t("me")),
        binds: true,
        server: Some(t(server)),
    }
}

fn whole(copy: Copy) -> Saved {
    Saved {
        size_on_disk: copy.managed().then_some(100),
        copy,
    }
}

/// Dart's copy of the ledger, kept only from the changes it hands over.
#[derive(Default)]
struct Shown {
    ledger: Ledger,
    rows: Vec<(Text, DownloadStatus)>,
    in_use: Vec<(Text, Copy)>,
    aside: Vec<(Text, Copy)>,
}

fn apply<V>(list: &mut Vec<(Text, V)>, key: Text, value: Option<V>) {
    let at = list.iter().position(|(k, _)| *k == key);
    match (at, value) {
        (Some(i), Some(v)) => list[i].1 = v,
        (Some(i), None) => drop(list.remove(i)),
        (None, Some(v)) => list.push((key, v)),
        (None, None) => {}
    }
}

impl Shown {
    fn with(copies: Vec<Copy>) -> Self {
        let mut shown = Shown::default();
        shown
            .ledger
            .load(copies.into_iter().map(whole).collect(), &[], &[]);
        shown.see();
        shown
    }

    fn see(&mut self) {
        for change in self.ledger.take_changes() {
            match change {
                Change::Row(k, s) => apply(&mut self.rows, k, s),
                Change::InUse(k, c) => apply(&mut self.in_use, k, c),
                Change::Aside(k, c) => apply(&mut self.aside, k, c),
            }
        }
    }

    fn row(&mut self, key: &Text) -> Option<DownloadStatus> {
        self.see();
        self.rows.iter().find(|(k, _)| k == key).map(|(_, s)| *s)
    }

    fn copy(&mut self, key: &Text) -> Option<Copy> {
        self.see();
        let found = self.in_use.iter().find(|(k, _)| k == key);
        found.map(|(_, c)| c.clone())
    }

    fn start(&mut self, id: &str) -> u64 {
        let begun = self.ledger.begin_download(key(id), &account("me"));
        assert!(!begun.joined);
        begun.ticket
    }

    fn room(&mut self, ticket: u64, max_bytes: i64) -> RoomStep {
        self.room_with(ticket, max_bytes, &[], true)
    }

    fn room_with(
        &mut self,
        ticket: u64,
        max_bytes: i64,
        protect: &[Text],
        may_evict: bool,
    ) -> RoomStep {
        let room = Room {
            incoming_bytes: 100,
            max_bytes,
            protect: protect.to_vec(),
            may_evict,
        };
        self.ledger.make_room(ticket, &account("me"), &room)
    }

    /// Records and saves the bytes of `ticket`.
    fn save(&mut self, ticket: u64, id: &str) -> bool {
        let recorded = self
            .ledger
            .record(ticket, &account("me"), download(id, 1000));
        if recorded {
            self.ledger.recorded(ticket, &t(&format!("{id}.mp3")));
        }
        recorded
    }
}

fn delete(id: &str) -> RoomStep {
    RoomStep::Delete(t(&format!("{id}.mp3")))
}

mod loading {
    use super::*;

    fn load(saved: Vec<Saved>, servers: &[Server]) -> (bool, Shown) {
        let mut shown = Shown::default();
        let changed = shown.ledger.load(saved, &[], servers);
        shown.see();
        (changed, shown)
    }

    #[test]
    fn a_download_reads_downloaded_and_a_pre_cache_has_no_row() {
        let (changed, mut shown) = load(vec![whole(download("a", 1)), whole(pre_cache("b"))], &[]);
        assert!(!changed);
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
        assert_eq!(shown.row(&key("b")), None);
        assert_eq!(shown.copy(&key("b")), Some(pre_cache("b")));
        assert_eq!(shown.ledger.used_bytes(), 200);
    }

    #[test]
    fn a_record_whose_file_is_gone_empty_or_cut_short_is_dropped() {
        for size_on_disk in [None, Some(0), Some(99)] {
            let saved = Saved {
                copy: download("a", 1),
                size_on_disk,
            };
            let (changed, mut shown) = load(vec![saved], &[]);
            assert!(changed);
            assert_eq!(shown.copy(&key("a")), None, "{size_on_disk:?}");
            assert_eq!(shown.row(&key("a")), None);
        }
    }

    #[test]
    fn a_missing_size_is_read_from_the_file() {
        let unsized_copy = Copy {
            size_bytes: 0,
            ..download("a", 1)
        };
        let (changed, mut shown) = load(vec![whole(unsized_copy)], &[]);
        assert!(changed);
        assert_eq!(shown.copy(&key("a")), Some(download("a", 1)));
    }

    #[test]
    fn an_on_device_song_needs_no_file() {
        let kept = Copy {
            file_name: None,
            size_bytes: 0,
            ..download("a", 1)
        };
        let (changed, mut shown) = load(vec![whole(kept)], &[]);
        assert!(!changed);
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
    }

    #[test]
    fn a_record_without_a_source_gets_its_only_owner() {
        let legacy = |id: &str| {
            whole(Copy {
                source: None,
                ..download(id, 1)
            })
        };
        let catalog = [
            (t("one"), Some(t("jellyfin"))),
            (t("two"), Some(t("jellyfin"))),
            (t("two"), Some(t("plex"))),
            // A third one doesn't make it unambiguous again.
            (t("two"), Some(t("subsonic"))),
        ];
        let mut shown = Shown::default();
        let saved = vec![legacy("one"), legacy("two"), legacy("none")];
        assert!(shown.ledger.load(saved, &catalog, &[]));
        assert_eq!(shown.row(&key("one")), Some(Downloaded));
        assert_eq!(shown.row(&key("two")), None);
        assert_eq!(shown.row(&cache_key(None, &t("two"))), Some(Downloaded));
        assert_eq!(shown.row(&cache_key(None, &t("none"))), Some(Downloaded));
    }

    #[test]
    fn another_servers_copy_is_set_aside_but_still_counts() {
        let (changed, mut shown) = load(
            vec![whole(plex_copy("1", Some("home"))), whole(download("a", 1))],
            &on_plex(Some("work")),
        );
        assert!(!changed);
        assert_eq!(shown.copy(&plex("1")), None);
        assert_eq!(shown.row(&plex("1")), None);
        assert_eq!(shown.aside.len(), 1);
        assert_eq!(shown.ledger.used_bytes(), 200);
    }

    #[test]
    fn a_copy_from_before_servers_were_recorded_gets_the_one_connected() {
        let (changed, mut shown) = load(vec![whole(plex_copy("1", None))], &on_plex(Some("home")));
        assert!(changed);
        assert_eq!(shown.copy(&plex("1")).unwrap().origin, Some(t("home")));
        // Signed out, nothing says which server it is from: it stays as it is.
        let (changed, mut shown) = load(vec![whole(plex_copy("1", None))], &on_plex(None));
        assert!(!changed);
        assert_eq!(shown.copy(&plex("1")).unwrap().origin, None);
    }
}

mod servers {
    use super::*;

    #[test]
    fn copies_follow_the_server_connected() {
        let mut shown = Shown::default();
        shown.ledger.load(
            vec![
                whole(plex_copy("1", Some("home"))),
                whole(plex_copy("1", Some("work"))),
                whole(download("a", 1)),
            ],
            &[],
            &on_plex(Some("home")),
        );
        assert_eq!(shown.copy(&plex("1")).unwrap().origin, Some(t("home")));

        assert!(shown.ledger.servers_changed(&on_plex(Some("work"))));
        assert_eq!(shown.copy(&plex("1")).unwrap().origin, Some(t("work")));
        assert_eq!(shown.row(&plex("1")), Some(Downloaded));

        assert!(shown.ledger.servers_changed(&on_plex(None)));
        assert_eq!(shown.copy(&plex("1")), None);
        assert_eq!(shown.row(&plex("1")), None);
        assert_eq!(shown.aside.len(), 2);
        assert_eq!(shown.row(&key("a")), Some(Downloaded));

        assert!(!shown.ledger.servers_changed(&on_plex(None)));
        assert!(shown.ledger.servers_changed(&on_plex(Some("home"))));
        assert_eq!(shown.copy(&plex("1")).unwrap().origin, Some(t("home")));
    }

    #[test]
    fn a_failed_row_stays_when_its_pre_cache_is_set_aside() {
        let mut shown = Shown::default();
        let warm = Copy {
            preloaded: true,
            ..plex_copy("1", Some("home"))
        };
        shown
            .ledger
            .load(vec![whole(warm)], &[], &on_plex(Some("home")));
        let ticket = shown
            .ledger
            .begin_download(plex("1"), &plex_session("home"))
            .ticket;
        shown.ledger.failed(ticket);
        shown.ledger.finish(ticket, None);
        shown.ledger.servers_changed(&on_plex(None));
        assert_eq!(shown.row(&plex("1")), Some(Failed));
    }

    #[test]
    fn a_download_is_dropped_once_its_server_is_not_the_one_connected() {
        for now in [plex_session("work"), {
            Session {
                server: None,
                ..plex_session("home")
            }
        }] {
            let mut ledger = Ledger::default();
            let ticket = ledger
                .begin_download(plex("1"), &plex_session("home"))
                .ticket;
            assert!(ledger.still_wanted(ticket, &plex_session("home")));
            assert!(!ledger.still_wanted(ticket, &now));
            // Connecting back doesn't revive it.
            assert!(!ledger.still_wanted(ticket, &plex_session("home")));
        }
    }

    #[test]
    fn a_file_is_named_after_its_server_too() {
        let mut ledger = Ledger::default();
        let name = |ledger: &mut Ledger, server: &str| {
            let ticket = ledger
                .begin_pre_cache(plex(server), &plex_session(server))
                .unwrap();
            ledger.file_base_name(ticket, Some(&t("plex")), &t("1"))
        };
        let (home, work) = (name(&mut ledger, "home"), name(&mut ledger, "work"));
        assert_ne!(home, work);
        // sha256("home"), and never the server's own identity.
        assert_eq!(home, t("plex_4ea140588150_1"));

        let ticket = ledger.begin_download(key("1"), &account("me")).ticket;
        assert_eq!(
            ledger.file_base_name(ticket, Some(&t("jellyfin")), &t("1")),
            t("jellyfin_1")
        );
        assert_eq!(ledger.file_base_name(ticket, None, &t("1")), t("local_1"));
    }
}

mod asking {
    use super::*;

    #[test]
    fn a_second_request_joins_the_first() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        let again = shown.ledger.begin_download(key("a"), &account("me"));
        assert_eq!(
            again,
            Begun {
                ticket,
                joined: true
            }
        );
    }

    #[test]
    fn asked_again_after_a_removal_it_goes_on_where_it_was() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Downloading);
        shown.ledger.remove(&key("a"));
        shown.ledger.removed(&key("a"));
        assert_eq!(shown.row(&key("a")), None);

        assert!(shown.ledger.begin_download(key("a"), &account("me")).joined);
        assert_eq!(shown.row(&key("a")), Some(Downloading));
        assert!(shown.ledger.still_wanted(ticket, &account("me")));
    }

    #[test]
    fn asked_again_once_it_gave_up_it_starts_afresh() {
        let mut shown = Shown::default();
        let first = shown.start("a");
        shown.ledger.set_phase(first, Downloading);
        shown.ledger.remove(&key("a"));
        shown.ledger.removed(&key("a"));
        assert!(!shown.ledger.still_wanted(first, &account("me")));

        let second = shown.start("a");
        shown.ledger.set_phase(second, Queued);
        // The first one's end touches nothing of the second's.
        shown.ledger.failed(first);
        shown.ledger.set_phase(first, Downloading);
        assert!(!shown.ledger.is_current(first));
        assert!(!shown.ledger.finish(first, None).current);
        assert_eq!(shown.row(&key("a")), Some(Queued));
        assert!(shown.ledger.is_current(second));
    }

    #[test]
    fn another_accounts_request_is_replaced_not_joined() {
        let mut shown = Shown::default();
        let first = shown.start("a");
        let second = shown.ledger.begin_download(key("a"), &account("you"));
        assert!(!second.joined);
        assert!(!shown.ledger.still_wanted(first, &account("me")));
        assert!(shown.ledger.still_wanted(second.ticket, &account("you")));
    }

    #[test]
    fn a_failure_shows_unless_it_was_canceled() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.failed(ticket);
        shown.ledger.finish(ticket, None);
        assert_eq!(shown.row(&key("a")), Some(Failed));

        let ticket = shown.start("b");
        shown.ledger.set_phase(ticket, Downloading);
        shown.ledger.remove(&key("b"));
        shown.ledger.failed(ticket);
        shown.ledger.finish(ticket, None);
        assert_eq!(shown.row(&key("b")), None);
    }

    #[test]
    fn a_removal_leaves_the_row_of_a_request_asked_since() {
        let mut shown = Shown::with(vec![download("a", 1)]);
        // The file is being deleted when the song is asked for again.
        shown.ledger.remove(&key("a"));
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Queued);
        shown.ledger.removed(&key("a"));
        assert_eq!(shown.row(&key("a")), Some(Queued));
    }

    #[test]
    fn asked_while_it_is_being_removed_it_is_fetched_again() {
        let mut shown = Shown::with(vec![download("a", 1)]);
        shown.ledger.remove(&key("a"));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
        let ticket = shown.start("a");
        assert_eq!(shown.ledger.need(ticket), Need::Fetch);
        shown.save(ticket, "a");
        shown.ledger.removed(&key("a"));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
    }

    #[test]
    fn a_request_out_never_hides_the_download_its_server_came_back_with() {
        let mut shown = Shown::default();
        shown.ledger.load(
            vec![whole(plex_copy("1", Some("home")))],
            &[],
            &on_plex(Some("work")),
        );
        let ticket = shown
            .ledger
            .begin_download(plex("1"), &plex_session("work"))
            .ticket;
        shown.ledger.set_phase(ticket, Queued);
        shown.ledger.servers_changed(&on_plex(Some("home")));
        shown.ledger.set_phase(ticket, Downloading);
        assert_eq!(shown.row(&plex("1")), Some(Downloaded));
        shown.ledger.failed(ticket);
        shown.ledger.finish(ticket, None);
        assert_eq!(shown.row(&plex("1")), Some(Downloaded));
    }

    #[test]
    fn a_removal_ending_leaves_a_song_waiting_for_the_network_waiting() {
        let mut shown = Shown::with(vec![download("a", 1)]);
        shown.ledger.remove(&key("a"));
        let held = shown.start("a");
        shown.ledger.set_phase(held, Queued);
        shown.ledger.finish(held, Some(vec![]));
        // Asked again: not decided yet, it still reads queued.
        let ticket = shown.start("a");
        shown.ledger.removed(&key("a"));
        assert_eq!(shown.row(&key("a")), Some(Queued));
        // And however it ends, nothing stays queued.
        shown.ledger.finish(ticket, None);
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn a_pre_cache_starts_only_for_a_track_nothing_has() {
        let me = account("me");
        let mut shown = Shown::with(vec![download("kept", 1)]);
        assert_eq!(shown.ledger.begin_pre_cache(key("kept"), &me), None);
        shown.start("asked");
        assert_eq!(shown.ledger.begin_pre_cache(key("asked"), &me), None);
        let ticket = shown.ledger.begin_pre_cache(key("new"), &me).unwrap();
        assert_eq!(shown.ledger.begin_pre_cache(key("new"), &me), None);
        shown.ledger.finish(ticket, None);
        assert!(shown.ledger.begin_pre_cache(key("new"), &me).is_some());
        assert_eq!(shown.row(&key("new")), None);
    }
}

mod holding {
    use super::*;

    fn held(shown: &mut Shown, id: &str) {
        let ticket = shown.start(id);
        shown.ledger.set_phase(ticket, Queued);
        let done = shown.ledger.finish(ticket, Some(vec![key("rest")]));
        assert!(done.held && !done.ask_again);
    }

    #[test]
    fn asks_again_under_the_same_account_with_what_it_protects() {
        let mut shown = Shown::default();
        held(&mut shown, "a");
        assert_eq!(shown.row(&key("a")), Some(Queued));
        let again = shown.ledger.retry_held(vec![(key("a"), Some(t("me")))]);
        assert_eq!(again, vec![(key("a"), vec![key("rest")])]);
        let again = shown.ledger.retry_held(vec![(key("a"), Some(t("me")))]);
        assert_eq!(again, vec![]);
    }

    #[test]
    fn another_account_drops_it() {
        let mut shown = Shown::default();
        held(&mut shown, "a");
        let again = shown.ledger.retry_held(vec![(key("a"), None)]);
        assert_eq!(again, vec![]);
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn a_removal_or_a_fresh_request_takes_it_off() {
        let mut shown = Shown::default();
        held(&mut shown, "a");
        held(&mut shown, "b");
        shown.ledger.remove(&key("a"));
        shown.start("b");
        let accounts = vec![(key("a"), Some(t("me"))), (key("b"), Some(t("me")))];
        assert_eq!(shown.ledger.retry_held(accounts), vec![]);
    }

    #[test]
    fn a_connection_change_while_it_was_being_decided_counts() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.network_changed();
        assert!(shown.ledger.finish(ticket, Some(vec![])).ask_again);
    }

    #[test]
    fn a_canceled_one_is_not_held() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Queued);
        shown.ledger.remove(&key("a"));
        assert!(!shown.ledger.finish(ticket, Some(vec![])).held);
        assert_eq!(shown.row(&key("a")), None);
    }
}

mod room {
    use super::*;

    #[test]
    fn evicts_one_at_a_time_and_only_what_it_must() {
        let mut shown = Shown::with(vec![
            download("new", 30),
            download("old", 10),
            download("mid", 20),
        ]);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 250), delete("old"));
        // Not forgotten before its file is gone.
        assert_eq!(shown.row(&key("old")), Some(Downloaded));
        assert_eq!(shown.room(ticket, 250), delete("mid"));
        assert_eq!(shown.row(&key("old")), None);
        assert_eq!(shown.room(ticket, 250), RoomStep::Write);
        assert_eq!(shown.row(&key("new")), Some(Downloaded));
        assert_eq!(shown.ledger.used_bytes(), 100);
    }

    #[test]
    fn a_song_pinned_or_played_meanwhile_is_kept() {
        let songs = vec![download("a", 10), download("b", 20), download("c", 30)];
        let mut shown = Shown::with(songs.clone());
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 200), delete("a"));
        shown.ledger.set_pinned(&key("b"), true);
        assert_eq!(shown.room(ticket, 200), delete("c"));

        let mut shown = Shown::with(songs);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 200), delete("a"));
        let playing = [key("b")];
        assert_eq!(shown.room_with(ticket, 200, &playing, true), delete("c"));
    }

    #[test]
    fn a_song_removed_meanwhile_makes_room_by_itself() {
        let mut shown = Shown::with(vec![
            download("a", 10),
            download("b", 20),
            download("c", 30),
        ]);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 200), delete("a"));
        shown.ledger.remove(&key("c"));
        assert_eq!(shown.room(ticket, 200), RoomStep::Write);
        assert_eq!(shown.row(&key("b")), Some(Downloaded));
    }

    #[test]
    fn the_same_id_from_two_providers_is_two_songs() {
        let of = |source: &str, accessed: i64| Copy {
            source: Some(t(source)),
            file_name: Some(t(&format!("{source}.mp3"))),
            ..download("1", accessed)
        };
        let copies = vec![of("subsonic", 3), of("plex", 1), of("jellyfin", 2)];
        // Oldest first whatever the provider, and the one playing is kept by
        // its provider too.
        let mut shown = Shown::with(copies.clone());
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 300), delete("plex"));
        let mut shown = Shown::with(copies);
        let ticket = shown.start("x");
        let playing = [plex("1")];
        assert_eq!(
            shown.room_with(ticket, 300, &playing, true),
            delete("jellyfin")
        );
        // Another provider's copy isn't the one written over.
        let ticket = shown.start("1");
        shown.ledger.remove(&key("1"));
        let ticket_again = shown.ledger.begin_download(key("1"), &account("me")).ticket;
        assert_eq!(ticket, ticket_again);
        assert_eq!(shown.room(ticket, 200), delete("plex"));
    }

    #[test]
    fn full_when_nothing_may_go() {
        let pinned = Copy {
            pinned: true,
            ..download("a", 1)
        };
        let mut shown = Shown::with(vec![pinned, download("b", 1)]);
        let ticket = shown.start("x");
        assert_eq!(
            shown.room_with(ticket, 200, &[key("b")], true),
            RoomStep::Full
        );
        assert_eq!(shown.room(ticket, 99), RoomStep::Full);
        assert_eq!(shown.rows.len(), 2);
    }

    #[test]
    fn a_canceled_download_evicts_nothing_more() {
        let mut shown = Shown::with(vec![download("a", 10), download("b", 20)]);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 100), delete("a"));
        shown.ledger.remove(&key("x"));
        assert_eq!(shown.room(ticket, 100), RoomStep::Stop);
        assert_eq!(shown.copy(&key("a")), None);
        assert!(shown.copy(&key("b")).is_some());
    }

    #[test]
    fn a_pre_cache_displaces_only_pre_caches_and_only_for_its_queue() {
        let me = account("me");
        let mut shown = Shown::with(vec![download("mine", 1), pre_cache("old")]);
        let ticket = shown.ledger.begin_pre_cache(key("x"), &me).unwrap();
        assert_eq!(shown.ledger.pre_cache_room(&[], 200, None), 100);
        assert_eq!(shown.ledger.pre_cache_room(&[key("old")], 200, None), 0);
        assert_eq!(
            shown.room_with(ticket, 200, &[key("old")], true),
            RoomStep::Stop
        );
        assert_eq!(shown.room_with(ticket, 200, &[], false), RoomStep::Stop);
        // In free space its queue doesn't matter.
        assert_eq!(shown.room_with(ticket, 300, &[], false), RoomStep::Write);
        assert_eq!(shown.room(ticket, 200), delete("old"));
        // Room made for a queue that moved on goes to the new one.
        assert_eq!(shown.room_with(ticket, 200, &[], false), RoomStep::Stop);
        assert_eq!(shown.room(ticket, 200), RoomStep::Write);
        assert_eq!(shown.row(&key("mine")), Some(Downloaded));
    }

    #[test]
    fn a_new_copy_of_a_song_takes_the_old_ones_place() {
        let mut shown = Shown::with(vec![pre_cache("x"), download("a", 1)]);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 200), RoomStep::Write);
        // Another server's copy of the same id is another file: it counts,
        // and may go.
        let mut shown = Shown::default();
        shown.ledger.load(
            vec![whole(plex_copy("1", Some("work")))],
            &[],
            &on_plex(Some("home")),
        );
        let now = plex_session("home");
        let ticket = shown.ledger.begin_download(plex("1"), &now).ticket;
        let room = Room {
            incoming_bytes: 100,
            max_bytes: 150,
            ..Room::default()
        };
        assert_eq!(
            shown.ledger.make_room(ticket, &now, &room),
            RoomStep::Delete(t("plex_work_1.mp3"))
        );
    }

    #[test]
    fn evicting_a_pre_cache_leaves_a_failed_row() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let failed = shown.start("a");
        shown.ledger.failed(failed);
        shown.ledger.finish(failed, None);
        let ticket = shown.start("x");
        assert_eq!(shown.room(ticket, 100), delete("a"));
        assert_eq!(shown.room(ticket, 100), RoomStep::Write);
        assert_eq!(shown.copy(&key("a")), None);
        assert_eq!(shown.row(&key("a")), Some(Failed));
    }
}

mod the_device_disk {
    use super::*;

    const MB: i64 = 1 << 20;

    impl Shown {
        fn disk(&mut self, ticket: u64, free_mb: i64, received_mb: i64, total_mb: i64) -> DiskStep {
            self.disk_with(ticket, free_mb, received_mb, Some(total_mb), &[], true)
        }

        fn disk_with(
            &mut self,
            ticket: u64,
            free_mb: i64,
            received_mb: i64,
            total_mb: Option<i64>,
            protect: &[Text],
            may_evict: bool,
        ) -> DiskStep {
            let disk = Disk {
                free_bytes: free_mb * MB,
                received: received_mb * MB,
                total: total_mb.map(|mb| mb * MB),
                protect: protect.to_vec(),
                may_evict,
            };
            self.ledger.disk_step(ticket, &account("me"), &disk)
        }
    }

    fn gone(id: &str) -> DiskStep {
        DiskStep::Delete(t(&format!("{id}.mp3")))
    }

    fn sized(copy: Copy, mb: i64) -> Copy {
        Copy {
            size_bytes: mb * MB,
            ..copy
        }
    }

    fn with(copies: Vec<Copy>) -> Shown {
        let mut shown = Shown::default();
        let saved = copies
            .into_iter()
            .map(|copy| Saved {
                size_on_disk: Some(copy.size_bytes),
                copy,
            })
            .collect();
        shown.ledger.load(saved, &[], &[]);
        shown
    }

    #[test]
    fn a_download_leaves_a_hundred_megabytes() {
        let mut shown = Shown::default();
        let ticket = shown.start("x");
        assert_eq!(shown.disk(ticket, 140, 0, 40), DiskStep::GoOn(16 * MB));
        assert_eq!(shown.disk(ticket, 124, 16, 40), DiskStep::GoOn(32 * MB));
        // Something else filled the disk meanwhile.
        assert_eq!(shown.disk(ticket, 107, 32, 40), DiskStep::Sweep);
        assert_eq!(shown.disk(ticket, 107, 32, 40), DiskStep::Full);
        // Freed again: the leftovers are looked for only once.
        assert_eq!(shown.disk(ticket, 108, 32, 40), DiskStep::GoOn(48 * MB));
        assert_eq!(shown.disk(ticket, 107, 32, 40), DiskStep::Full);
    }

    #[test]
    fn one_of_unknown_size_goes_on_a_piece_at_a_time() {
        let mut shown = Shown::default();
        let ticket = shown.start("x");
        let mut step = |free| shown.disk_with(ticket, free, 0, None, &[], true);
        assert_eq!(step(116), DiskStep::GoOn(16 * MB));
        assert_eq!(step(115), DiskStep::Sweep);
        assert_eq!(step(115), DiskStep::Full);
    }

    #[test]
    fn pre_caches_give_way_and_downloads_never_do() {
        let mut shown = with(vec![
            sized(download("mine", 1), 90),
            sized(pre_cache("a"), 30),
            sized(pre_cache("b"), 30),
            sized(pre_cache("c"), 30),
        ]);
        let ticket = shown.start("x");
        assert_eq!(shown.disk(ticket, 100, 0, 50), DiskStep::Sweep);
        // The free space read before still counts what was deleted since:
        // some disks are slow to say so.
        assert_eq!(shown.disk(ticket, 100, 0, 50), gone("a"));
        assert_eq!(shown.disk(ticket, 100, 0, 50), gone("b"));
        assert_eq!(shown.disk(ticket, 100, 0, 50), DiskStep::GoOn(16 * MB));
        assert!(shown.copy(&key("c")).is_some());

        // One that won't fit even so deletes nothing.
        let ticket = shown.start("y");
        assert_eq!(shown.disk(ticket, 100, 0, 90), DiskStep::Sweep);
        assert_eq!(shown.disk(ticket, 100, 0, 90), DiskStep::Full);
        assert!(shown.copy(&key("c")).is_some());
        assert!(shown.copy(&key("mine")).is_some());
    }

    #[test]
    fn a_pinned_or_protected_pre_cache_stays() {
        let pinned = Copy {
            pinned: true,
            ..pre_cache("pinned")
        };
        let mut shown = with(vec![sized(pinned, 50), sized(pre_cache("next"), 50)]);
        let ticket = shown.start("x");
        let next = [key("next")];
        for step in [DiskStep::Sweep, DiskStep::Full] {
            assert_eq!(shown.disk_with(ticket, 100, 0, Some(20), &next, true), step);
        }
        assert_eq!(shown.disk(ticket, 100, 0, 20), gone("next"));
    }

    #[test]
    fn downloads_side_by_side_dont_count_on_the_same_space() {
        let mut shown = Shown::default();
        let (a, b) = (shown.start("a"), shown.start("b"));
        assert_eq!(shown.disk(a, 200, 0, 60), DiskStep::GoOn(16 * MB));
        assert_eq!(shown.disk(b, 200, 0, 60), DiskStep::Sweep);
        assert_eq!(shown.disk(b, 200, 0, 60), DiskStep::Full);
        // The first was let in, and keeps its place.
        assert_eq!(shown.disk(a, 184, 16, 60), DiskStep::GoOn(32 * MB));
        shown.ledger.finish(b, None);
        // One that ended leaves its room to others.
        shown.ledger.finish(a, None);
        let c = shown.start("c");
        assert_eq!(shown.disk(c, 200, 0, 60), DiskStep::GoOn(16 * MB));
    }

    #[test]
    fn a_pre_cache_leaves_more_and_yields_to_downloads() {
        let me = account("me");
        let mut shown = with(vec![sized(pre_cache("old"), 20)]);
        let warm = shown.ledger.begin_pre_cache(key("x"), &me).unwrap();
        assert_eq!(shown.disk(warm, 520, 0, 20), DiskStep::GoOn(16 * MB));
        // A download doesn't wait for it, and it stops for the download.
        let ticket = shown.start("mine");
        assert_eq!(shown.disk(ticket, 160, 0, 60), DiskStep::GoOn(16 * MB));
        assert_eq!(shown.disk(warm, 520, 16, 20), DiskStep::Stop);
        shown.ledger.finish(ticket, None);
        // It takes an older one's place, but only for the queue playing.
        assert_eq!(
            shown.disk_with(warm, 490, 0, Some(20), &[], false),
            DiskStep::Stop
        );
        assert_eq!(shown.disk(warm, 510, 0, 20), gone("old"));
        assert_eq!(shown.disk(warm, 510, 0, 20), DiskStep::GoOn(16 * MB));
    }

    #[test]
    fn a_pre_cache_isnt_started_on_a_nearly_full_disk() {
        let shown = with(vec![sized(pre_cache("old"), 20)]);
        let room = |free: Option<i64>| {
            shown
                .ledger
                .pre_cache_room(&[], 1000 * MB, free.map(|mb| mb * MB))
        };
        assert_eq!(room(None), 1000 * MB);
        assert_eq!(room(Some(600)), 120 * MB);
        assert_eq!(room(Some(480)), 0);
        assert_eq!(room(Some(100)), -380 * MB);
    }

    #[test]
    fn a_removed_download_stops() {
        let mut shown = with(vec![sized(pre_cache("a"), 50)]);
        let ticket = shown.start("x");
        assert_eq!(shown.disk(ticket, 100, 0, 20), DiskStep::Sweep);
        assert_eq!(shown.disk(ticket, 100, 0, 20), gone("a"));
        shown.ledger.remove(&key("x"));
        assert_eq!(shown.disk(ticket, 100, 0, 20), DiskStep::Stop);
        assert_eq!(shown.copy(&key("a")), None);
    }
}

mod a_lower_limit {
    use super::*;

    #[test]
    fn takes_only_pre_caches_and_only_what_is_over() {
        let shown = Shown::with(vec![
            download("mine", 1),
            Copy {
                last_accessed: Some(5),
                ..pre_cache("played")
            },
            pre_cache("a"),
            pre_cache("b"),
        ]);
        let ids = |protect: &[Text], max| -> Vec<Text> {
            let victims = shown.ledger.over_limit(protect, max);
            victims.into_iter().map(|c| c.track_id).collect()
        };
        assert_eq!(ids(&[], 400), Vec::<Text>::new());
        assert_eq!(ids(&[], 250), vec![t("a"), t("b")]);
        assert_eq!(ids(&[key("a")], 250), vec![t("b"), t("played")]);
        // Downloads stay, however low it is.
        assert_eq!(ids(&[], 0), vec![t("a"), t("b"), t("played")]);
    }
}

mod saving {
    use super::*;

    #[test]
    fn a_download_reads_downloaded_once_its_record_is_saved() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Downloading);
        assert!(shown
            .ledger
            .record(ticket, &account("me"), download("a", 1)));
        assert_eq!(shown.row(&key("a")), Some(Downloading));
        shown.ledger.recorded(ticket, &t("a.mp3"));
        shown.ledger.finish(ticket, None);
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
        assert_eq!(shown.copy(&key("a")), Some(download("a", 1)));
    }

    #[test]
    fn a_pre_cache_has_no_row_no_play_and_gives_way_to_a_download() {
        let me = account("me");
        let mut shown = Shown::default();
        let ticket = shown.ledger.begin_pre_cache(key("a"), &me).unwrap();
        assert!(shown.ledger.may_commit(ticket, &me));
        assert!(shown.save(ticket, "a"));
        assert_eq!(
            shown.copy(&key("a")),
            Some(pre_cache("a")).map(|c| Copy {
                cached_at: Some(0),
                ..c
            })
        );
        assert_eq!(shown.row(&key("a")), None);

        let ticket = shown.ledger.begin_pre_cache(key("b"), &me).unwrap();
        shown.start("b");
        assert!(!shown.ledger.may_commit(ticket, &me));
    }

    #[test]
    fn a_record_that_cannot_be_saved_is_taken_back() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Downloading);
        shown
            .ledger
            .record(ticket, &account("me"), download("a", 1));
        assert!(shown.ledger.undo_record(ticket, &t("a.mp3")));
        assert_eq!(shown.copy(&key("a")), None);
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn what_it_replaced_comes_back_with_the_file_they_share() {
        for (file, remove_file) in [("a.mp3", false), ("a.flac", true)] {
            let mut shown = Shown::with(vec![pre_cache("a")]);
            let ticket = shown.start("a");
            let fetched = Copy {
                file_name: Some(t(file)),
                ..download("a", 1)
            };
            shown.ledger.record(ticket, &account("me"), fetched);
            assert_eq!(shown.ledger.undo_record(ticket, &t(file)), remove_file);
            assert_eq!(shown.copy(&key("a")), Some(pre_cache("a")));
        }
    }

    #[test]
    fn nothing_comes_back_for_a_song_removed_while_it_was_saved() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        shown
            .ledger
            .record(ticket, &account("me"), download("a", 1));
        shown.ledger.remove(&key("a"));
        assert!(shown.ledger.undo_record(ticket, &t("a.mp3")));
        assert_eq!(shown.copy(&key("a")), None);

        // Asked again once its record was being saved, it can't be taken
        // back: the removal has its file.
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown
            .ledger
            .record(ticket, &account("me"), download("a", 1));
        shown.ledger.remove(&key("a"));
        assert!(!shown.ledger.begin_download(key("a"), &account("me")).joined);
        shown.ledger.recorded(ticket, &t("a.mp3"));
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn given_up_after_its_file_was_written_it_keeps_one_a_copy_plays_from() {
        // It went over the pre-cached copy, the same song.
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        assert_eq!(shown.room(ticket, 1000), RoomStep::Write);
        let other = account("other");
        assert!(!shown.ledger.record(ticket, &other, download("a", 1)));
        assert!(shown.ledger.uses(&t("a.mp3")));
        shown.ledger.remove(&key("a"));
        assert!(!shown.ledger.uses(&t("a.mp3")));
    }

    #[test]
    fn removed_with_the_copy_it_was_written_over_it_starts_afresh() {
        // The removal takes the pre-cached copy's file, which is this one's.
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        assert_eq!(shown.room(ticket, 1000), RoomStep::Write);
        assert_eq!(shown.ledger.remove(&key("a")), Some(pre_cache("a")));
        assert!(!shown.ledger.begin_download(key("a"), &account("me")).joined);
        assert!(!shown.save(ticket, "a"));

        // With no copy there, the file is its own, and it goes on.
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        assert_eq!(shown.room(ticket, 1000), RoomStep::Write);
        assert_eq!(shown.ledger.remove(&key("a")), None);
        assert!(shown.ledger.begin_download(key("a"), &account("me")).joined);
        assert!(shown.save(ticket, "a"));
    }

    #[test]
    fn a_row_is_never_left_behind_by_a_request_that_took_it_and_ended() {
        // Canceled while its record is saved, and asked again meanwhile: the
        // second ends first, then the clear takes the copy.
        for saved in [true, false] {
            let mut shown = Shown::default();
            let first = shown.start("a");
            shown.ledger.set_phase(first, Downloading);
            shown
                .ledger
                .record(first, &account("me"), download("a", 1000));
            shown.ledger.cancel_all();
            let second = shown.start("a");
            assert_eq!(shown.ledger.need(second), Need::Fetch);
            shown.ledger.finish(second, None);
            shown.ledger.deleted(&download("a", 1000));
            if saved {
                shown.ledger.recorded(first, &t("a.mp3"));
            } else {
                shown.ledger.undo_record(first, &t("a.mp3"));
            }
            shown.ledger.finish(first, None);
            assert_eq!(shown.row(&key("a")), None);
        }
    }

    #[test]
    fn a_promotion_changes_only_the_record() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        assert_eq!(shown.ledger.need(ticket), Need::Promotion);
        assert!(shown.ledger.promote(ticket, 500));
        assert_eq!(shown.row(&key("a")), None);
        assert_eq!(shown.ledger.promoted(ticket), Promoted::Done);
        assert_eq!(shown.copy(&key("a")), Some(download("a", 500)));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
        assert_eq!(shown.ledger.need(ticket), Need::Nothing);
    }

    #[test]
    fn a_promotion_that_cannot_be_saved_stays_a_pre_cache() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        shown.ledger.promote(ticket, 500);
        shown.ledger.undo_promotion(ticket);
        assert_eq!(shown.copy(&key("a")), Some(pre_cache("a")));
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn a_promotion_whose_copy_went_fetches_unless_it_was_canceled() {
        // Evicted while it waited for its turn.
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        shown.ledger.deleted(&pre_cache("a"));
        assert!(!shown.ledger.promote(ticket, 500));
        assert_eq!(shown.ledger.need(ticket), Need::Fetch);

        // Cleared while it was being saved, then asked for again.
        for again in [false, true] {
            let mut shown = Shown::with(vec![pre_cache("a")]);
            let ticket = shown.start("a");
            shown.ledger.promote(ticket, 500);
            shown.ledger.cancel_all();
            for copy in shown.ledger.clear(false) {
                shown.ledger.deleted(&copy);
            }
            if again {
                shown.ledger.begin_download(key("a"), &account("me"));
            }
            let ended = shown.ledger.promoted(ticket);
            let want = if again {
                Promoted::Fetch
            } else {
                Promoted::Canceled
            };
            assert_eq!(ended, want);
            assert_eq!(shown.row(&key("a")), None);
        }
    }

    #[test]
    fn an_on_device_song_is_only_kept_once_saved() {
        let song = Copy {
            file_name: None,
            size_bytes: 0,
            ..download("a", 1)
        };
        let mut shown = Shown::default();
        shown.ledger.keep_on_device(song.clone());
        assert!(!shown.ledger.kept_on_device(&key("a"), false));
        assert_eq!(shown.copy(&key("a")), None);

        shown.ledger.keep_on_device(song.clone());
        assert!(shown.ledger.kept_on_device(&key("a"), true));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));

        // Cleared while it was being saved.
        shown.ledger.keep_on_device(song);
        shown.ledger.remove(&key("a"));
        assert!(!shown.ledger.kept_on_device(&key("a"), true));
    }
}

mod clearing {
    use super::*;

    #[test]
    fn takes_everything_the_copies_set_aside_too() {
        let mut shown = Shown::default();
        shown.ledger.load(
            vec![
                whole(download("a", 1)),
                whole(plex_copy("1", Some("work"))),
                whole(pre_cache("b")),
            ],
            &[],
            &on_plex(Some("home")),
        );
        let ticket = shown.start("x");
        shown.ledger.set_phase(ticket, Downloading);
        shown.ledger.cancel_all();
        let cleared = shown.ledger.clear(false);
        assert_eq!(cleared.len(), 3);
        assert_eq!(shown.row(&key("x")), None);
        for copy in &cleared {
            shown.ledger.deleted(copy);
        }
        shown.see();
        assert!(shown.rows.is_empty() && shown.in_use.is_empty() && shown.aside.is_empty());
        assert!(!shown.ledger.may_commit(ticket, &account("me")));
    }

    #[test]
    fn keeps_pinned_copies_and_a_download_asked_again_since() {
        let mut shown = Shown::with(vec![download("a", 1), download("b", 1)]);
        shown.ledger.set_pinned(&key("a"), true);
        let ticket = shown.start("x");
        shown.ledger.set_phase(ticket, Queued);
        shown.ledger.cancel_all();
        shown.ledger.begin_download(key("x"), &account("me"));
        let cleared = shown.ledger.clear(true);
        assert_eq!(cleared, vec![download("b", 1)]);
        assert_eq!(shown.row(&key("x")), Some(Queued));
    }

    #[test]
    fn drops_what_the_network_held() {
        let mut shown = Shown::default();
        let ticket = shown.start("a");
        shown.ledger.set_phase(ticket, Queued);
        shown.ledger.finish(ticket, Some(vec![]));
        shown.ledger.cancel_all();
        shown.ledger.clear(false);
        assert_eq!(shown.row(&key("a")), None);
        let again = shown.ledger.retry_held(vec![(key("a"), Some(t("me")))]);
        assert_eq!(again, vec![]);
    }

    #[test]
    fn a_deleted_file_forgets_only_its_own_copy() {
        // The other server's copy was deleted while the servers changed; the
        // one now in use under the same key has its own file.
        let mut shown = Shown::default();
        shown.ledger.load(
            vec![
                whole(plex_copy("1", Some("home"))),
                whole(plex_copy("1", Some("work"))),
            ],
            &[],
            &on_plex(Some("home")),
        );
        shown.ledger.servers_changed(&on_plex(Some("work")));
        shown.ledger.deleted(&plex_copy("1", Some("home")));
        assert_eq!(shown.copy(&plex("1")), Some(plex_copy("1", Some("work"))));
        shown.see();
        assert!(shown.aside.is_empty());
        shown.ledger.deleted(&plex_copy("1", Some("home")));
        assert_eq!(shown.row(&plex("1")), Some(Downloaded));
    }

    #[test]
    fn a_song_fetched_again_since_is_not_the_clears_to_take() {
        let mut shown = Shown::with(vec![download("a", 1)]);
        let cleared = shown.ledger.clear(false);
        assert!(shown.ledger.clears(&cleared[0]));
        shown.ledger.remove(&key("a"));
        assert!(!shown.ledger.clears(&cleared[0]));
        let ticket = shown.start("a");
        let again = Copy {
            cached_at: Some(9),
            ..download("a", 9)
        };
        shown.ledger.record(ticket, &account("me"), again.clone());
        shown.ledger.recorded(ticket, &t("a.mp3"));
        // The same file name, but another file.
        assert!(!shown.ledger.clears(&cleared[0]));
        shown.ledger.deleted(&cleared[0]);
        assert_eq!(shown.copy(&key("a")), Some(again));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
    }

    #[test]
    fn a_copy_being_cleared_does_not_come_back_when_its_successor_is_not_saved() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let cleared = shown.ledger.clear(false);
        assert!(shown.ledger.clears(&cleared[0]));
        // Asked for again, and written to the same file, before the clear
        // hears that the old one is gone.
        let ticket = shown.start("a");
        let again = Copy {
            cached_at: Some(9),
            ..download("a", 9)
        };
        shown.ledger.record(ticket, &account("me"), again);
        assert!(shown.ledger.undo_record(ticket, &t("a.mp3")));
        shown.ledger.deleted(&cleared[0]);
        assert_eq!(shown.copy(&key("a")), None);
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn what_a_download_replaced_goes_with_the_file_a_clear_is_deleting() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let ticket = shown.start("a");
        let again = Copy {
            cached_at: Some(9),
            ..download("a", 9)
        };
        shown.ledger.record(ticket, &account("me"), again);
        let cleared = shown.ledger.clear(false);
        assert!(shown.ledger.clears(&cleared[0]));
        shown.ledger.undo_record(ticket, &t("a.mp3"));
        shown.ledger.deleted(&cleared[0]);
        assert_eq!(shown.copy(&key("a")), None);
        assert_eq!(shown.row(&key("a")), None);
    }

    #[test]
    fn leaves_the_file_a_download_is_writing_over_an_old_copy() {
        let mut shown = Shown::with(vec![pre_cache("a")]);
        let cleared = shown.ledger.clear(false);
        let ticket = shown.start("a");
        assert_eq!(shown.room(ticket, 1000), RoomStep::Write);
        assert!(!shown.ledger.clears(&cleared[0]));
        assert_eq!(shown.copy(&key("a")), None);
        assert!(shown.save(ticket, "a"));
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
    }

    #[test]
    fn a_pinned_copy_kept_still_reads_downloaded_under_a_request() {
        // The song was asked for again while its removal was under way, and
        // the removal failed.
        let mut shown = Shown::with(vec![download("a", 1)]);
        let copy = shown.ledger.remove(&key("a")).unwrap();
        shown.start("a");
        shown.ledger.put_back(copy);
        shown.ledger.set_pinned(&key("a"), true);
        shown.ledger.cancel_all();
        assert_eq!(shown.ledger.clear(true), vec![]);
        assert_eq!(shown.row(&key("a")), Some(Downloaded));
    }

    #[test]
    fn unsaved_it_keeps_on_device_songs_only() {
        let song = Copy {
            file_name: None,
            size_bytes: 0,
            ..download("here", 1)
        };
        let mut shown = Shown::with(vec![download("a", 1), song.clone()]);
        let cleared = shown.ledger.clear(false);
        for copy in &cleared {
            shown.ledger.deleted(copy);
        }
        shown.ledger.clear_not_saved(cleared);
        assert_eq!(shown.copy(&key("a")), None);
        assert_eq!(shown.copy(&key("here")), Some(song));
        assert_eq!(shown.row(&key("here")), Some(Downloaded));
    }

    #[test]
    fn a_removal_that_fails_puts_the_copy_back_unless_replaced() {
        let mut shown = Shown::with(vec![download("a", 1)]);
        let copy = shown.ledger.remove(&key("a")).unwrap();
        assert_eq!(shown.ledger.used_bytes(), 0);
        shown.ledger.put_back(copy.clone());
        assert_eq!(shown.copy(&key("a")), Some(copy.clone()));
        shown.ledger.played(&key("a"), 77);
        shown.ledger.put_back(copy);
        assert_eq!(shown.copy(&key("a")).unwrap().last_accessed, Some(77));
    }
}

#[test]
fn a_pin_changes_once() {
    let mut shown = Shown::with(vec![download("a", 1)]);
    assert!(shown.ledger.set_pinned(&key("a"), true));
    assert!(!shown.ledger.set_pinned(&key("a"), true));
    assert!(shown.copy(&key("a")).unwrap().pinned);
    assert!(!shown.ledger.set_pinned(&key("none"), true));
    assert!(!shown.ledger.played(&key("none"), 1));
}
