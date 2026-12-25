//! What the playlist book decides, one situation at a time. The random
//! orders are in `playlist_book_run_test`.

use crate::playlist_book::*;
use crate::playlist_status::SyncState;
use crate::playlists::{Catalog, Key, Remote, Source};
use crate::song_origins::{Origins, State};

fn k(text: &str) -> Key {
    text.encode_utf16().collect()
}

fn ks(texts: &[&str]) -> Vec<Key> {
    texts.iter().map(|t| k(t)).collect()
}

fn listed(id: &str, name: &str, tracks: &[&str]) -> Remote {
    Remote {
        remote_id: k(id),
        name: k(name),
        tracks: ks(tracks),
    }
}

/// Subsonic signed in to `account`, and nothing recorded before origins were.
fn subsonic_at(account: &str) -> Origins {
    let mut origins = Origins::default();
    origins.states[0] = State {
        binds: true,
        current: Some(k(account)),
        legacy: None,
    };
    origins
}

struct Bench {
    book: Book,
    account: Option<Key>,
    imported: usize,
}

const SERVER: Source = Source::Subsonic;

impl Bench {
    fn new() -> Self {
        Bench {
            book: Book::default(),
            account: Some(k("me")),
            imported: 0,
        }
    }

    fn get(&self, id: &str) -> &Playlist {
        self.book.get(&k(id)).expect("no such playlist")
    }

    fn ids(&self) -> Vec<String> {
        self.book
            .playlists()
            .map(|p| String::from_utf16_lossy(&p.id))
            .collect()
    }

    /// The change was staged, and saved.
    fn save(&mut self, staged: Staged) {
        assert!(staged.is_some(), "nothing was staged");
        self.book.commit(Vec::new());
    }

    fn device(&mut self, id: &str, songs: &[&str]) {
        let (_, create) = self.book.create(k(id), k(id), None, Source::Local, None);
        assert_eq!(create, None);
        self.book.commit(Vec::new());
        if !songs.is_empty() {
            self.add(id, songs);
        }
    }

    fn add(&mut self, id: &str, songs: &[&str]) {
        let (staged, _) = self.book.add(&k(id), &ks(songs), &Origins::default());
        self.save(staged);
    }

    /// Made here, its create queued.
    fn creating(&mut self, id: &str) -> u64 {
        let account = self.account.clone();
        let (_, create) = self
            .book
            .create(k(id), k(id), None, SERVER, account.as_ref());
        self.book.commit(Vec::new());
        self.book.create_queued(create.unwrap());
        self.book.push_queued(&k(id));
        create.unwrap()
    }

    fn create_over(&mut self, id: &str, ticket: u64) {
        self.book.push_ended(&k(id));
        self.book.create_ended(ticket);
    }

    fn failed_create(&mut self, id: &str) {
        let ticket = self.creating(id);
        assert!(self.book.create_sent(ticket, self.account.as_ref()));
        let error = k("no answer");
        let staged = self
            .book
            .create_answered(ticket, &k(id), None, Some(&error));
        self.save(staged);
        self.create_over(id, ticket);
    }

    fn synced(&mut self, id: &str, remote: &str) {
        let ticket = self.creating(id);
        assert!(self.book.create_sent(ticket, self.account.as_ref()));
        let staged = self
            .book
            .create_answered(ticket, &k(id), Some(&k(remote)), None);
        self.save(staged);
        self.create_over(id, ticket);
    }

    /// A refresh that has asked the server.
    fn asked(&mut self) -> u64 {
        let account = self.account.clone();
        let (ticket, joined) = self.book.refresh(vec![(SERVER, account.clone())]);
        assert!(!joined);
        assert!(self.book.asks(ticket, SERVER, account.as_ref()));
        ticket
    }

    fn land(&mut self, ticket: u64, answer: Vec<Remote>, unread: &[&str]) -> (Outcome, Vec<Key>) {
        self.book
            .answered(ticket, SERVER, Some((answer, ks(unread))));
        let account = self.account.clone();
        let staged = self
            .book
            .merge(ticket, SERVER, account.as_ref(), &Origins::default());
        if let Some(next) = staged {
            let new = next.iter().filter(|n| n.from.is_none()).count();
            let ids = (0..new)
                .map(|_| {
                    self.imported += 1;
                    k(&format!("i{}", self.imported))
                })
                .collect();
            self.book.commit(ids);
        }
        let outcome = self.book.merged(ticket);
        self.book.refresh_ended(ticket);
        outcome
    }

    fn refreshed(&mut self, answer: Vec<Remote>) -> (Outcome, Vec<Key>) {
        let ticket = self.asked();
        self.land(ticket, answer, &[])
    }
}

// Edits.

#[test]
fn a_change_the_disk_refuses_leaves_nothing_behind() {
    let mut b = Bench::new();
    b.device("p", &["a"]);
    assert!(b.book.rename(&k("p"), k("New"), None).is_some());
    b.book.discard();
    assert_eq!(b.get("p").name, k("p"));
    // Nor does it come back with the next one.
    b.add("p", &["b"]);
    assert_eq!(b.get("p").name, k("p"));
    assert_eq!(b.get("p").tracks, ks(&["a", "b"]));
}

#[test]
fn an_empty_description_takes_it_away_and_none_keeps_it() {
    let mut b = Bench::new();
    b.device("p", &[]);
    for (given, left) in [
        (Some("words"), Some("words")),
        (None, Some("words")),
        (Some(""), None),
    ] {
        let staged = b.book.rename(&k("p"), k("p"), given.map(k));
        b.save(staged);
        assert_eq!(b.get("p").description, left.map(k));
    }
}

#[test]
fn an_edit_that_changes_nothing_stages_nothing() {
    let mut b = Bench::new();
    b.device("p", &["a"]);
    let none = Origins::default();
    assert_eq!(b.book.add(&k("p"), &ks(&["a"]), &none), (None, vec![]));
    assert_eq!(b.book.remove(&k("p"), &k("x")), (None, vec![]));
    assert_eq!(b.book.restore(&k("p"), &k("a"), &[0], &none), None);
    assert_eq!(b.book.restore(&k("p"), &k("b"), &[], &none), None);
    assert_eq!(b.book.reorder(&k("p"), 0, 0, None), None);
    assert_eq!(b.book.delete(&k("gone")), None);
    assert!(b.book.idle());
}

#[test]
fn undo_puts_every_copy_back_where_it_stood() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "Mix", &["a", "b", "a", "c"])]);
    let (staged, stood) = b.book.remove(&k("i1"), &k("a"));
    b.save(staged);
    assert_eq!(stood, [0, 2]);
    let staged = b
        .book
        .restore(&k("i1"), &k("a"), &stood, &Origins::default());
    b.save(staged);
    assert_eq!(b.get("i1").tracks, ks(&["a", "b", "a", "c"]));
}

#[test]
fn a_device_playlist_records_whose_song_was_added_until_it_goes() {
    let mut b = Bench::new();
    b.device("p", &[]);
    let songs = ks(&["subsonic:1", "/a.flac"]);
    let (staged, _) = b.book.add(&k("p"), &songs, &subsonic_at("me"));
    b.save(staged);
    assert_eq!(b.get("p").origins, [(k("subsonic:1"), k("me"))]);
    let (staged, _) = b.book.remove(&k("p"), &songs[0]);
    b.save(staged);
    assert_eq!(b.get("p").origins, []);
}

#[test]
fn a_moved_file_keeps_its_place_in_device_playlists_only() {
    let mut b = Bench::new();
    b.device("p", &["/a", "/old", "/b"]);
    b.device("both", &["/new", "/old"]);
    b.device("other", &["/a"]);
    b.refreshed(vec![listed("s1", "Mix", &["/old"])]);
    let staged = b.book.reassign(&k("/old"), &k("/new"));
    let next = staged.clone().unwrap();
    assert!(next.iter().flat_map(|n| &n.change).all(|c| !c.touched));
    b.save(staged);
    assert_eq!(b.get("p").tracks, ks(&["/a", "/new", "/b"]));
    assert_eq!(b.get("both").tracks, ks(&["/new"]));
    assert_eq!(b.get("i1").tracks, ks(&["/old"]));
    // Asked again, there is nothing left to do.
    assert_eq!(b.book.reassign(&k("/old"), &k("/new")), None);
}

#[test]
fn old_bare_ids_are_rekeyed_only_when_one_song_has_them() {
    let mut b = Bench::new();
    b.device("p", &["1", "2", "/a.flac", "3"]);
    b.refreshed(vec![listed("s1", "Mix", &["7", "subsonic:8"])]);
    assert_eq!(b.book.holds_songs(), (true, true));
    let catalog = Catalog::new(&[
        (k("1"), k("jellyfin:1")),
        (k("2"), k("jellyfin:2")),
        (k("2"), k("subsonic:2")),
        (k("/a.flac"), k("/a.flac")),
    ]);
    let staged = b.book.migrate(&catalog);
    b.save(staged);
    // 2 could be either server's, and 3 is nobody's: neither is guessed.
    assert_eq!(b.get("p").tracks, ks(&["jellyfin:1", "2", "/a.flac", "3"]));
    assert_eq!(b.get("i1").tracks, ks(&["subsonic:7", "subsonic:8"]));
    assert_eq!(b.book.migrate(&catalog), None);
}

// Creates.

#[test]
fn a_create_the_app_closed_on_is_loaded_as_failed() {
    let mut b = Bench::new();
    b.creating("p");
    let stored: Vec<Playlist> = b.book.playlists().cloned().collect();
    let mut b = Bench::new();
    b.book.load(stored);
    assert_eq!(b.get("p").state, SyncState::SyncFailed);
    assert_eq!(b.get("p").error, Some(k(UNFINISHED_CREATE)));
    // And the next refresh sends it again.
    let (_, retries) = b.refreshed(vec![]);
    assert_eq!(retries, ks(&["p"]));
}

#[test]
fn a_failed_create_is_sent_again_once() {
    let mut b = Bench::new();
    b.failed_create("p");
    let (_, retries) = b.refreshed(vec![]);
    assert_eq!(retries, ks(&["p"]));
    let ticket = b.book.retry(&k("p"), Some(&k("me"))).unwrap();
    b.book.push_queued(&k("p"));
    let staged = b.book.retry_marked(&k("p"));
    b.save(staged);
    assert!(b.book.awaits_create(&k("p")));
    // While it is out, another refresh leaves it alone.
    let (_, retries) = b.refreshed(vec![]);
    assert_eq!(retries, ks(&[]));
    assert!(b.book.create_sent(ticket, Some(&k("me"))));
    let staged = b
        .book
        .create_answered(ticket, &k("p"), Some(&k("s1")), None);
    b.save(staged);
    b.create_over("p", ticket);
    assert_eq!(b.get("p").state, SyncState::Synced);
    let (_, retries) = b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(retries, ks(&[]));
    assert!(b.book.idle());
}

#[test]
fn a_create_never_sent_for_another_account_goes_once_its_own_is_back() {
    let mut b = Bench::new();
    let ticket = b.creating("p");
    assert!(!b.book.create_sent(ticket, Some(&k("you"))));
    b.create_over("p", ticket);
    assert_eq!(b.get("p").state, SyncState::PendingCreate);
    let (_, retries) = b.refreshed(vec![]);
    assert_eq!(retries, ks(&["p"]));
    assert!(b.book.retry(&k("p"), Some(&k("you"))).is_none());
    assert!(b.book.retry(&k("p"), Some(&k("me"))).is_some());
}

#[test]
fn a_create_that_landed_unanswered_is_adopted_not_doubled() {
    let mut b = Bench::new();
    b.failed_create("p");
    let (_, retries) = b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(retries, ks(&[]));
    assert_eq!(b.ids(), ["p"]);
    assert_eq!(b.get("p").remote_id, Some(k("s1")));
    assert_eq!(b.get("p").state, SyncState::Synced);
}

#[test]
fn a_server_playlist_with_other_songs_is_not_the_failed_create() {
    let mut b = Bench::new();
    b.failed_create("p");
    let (_, retries) = b.refreshed(vec![listed("s1", "p", &["a"])]);
    assert_eq!(retries, ks(&["p"]));
    assert_eq!(b.ids(), ["p", "i1"]);
}

#[test]
fn a_refresh_that_lists_a_create_before_it_answers_adds_no_copy() {
    let mut b = Bench::new();
    let ticket = b.creating("p");
    assert!(b.book.create_sent(ticket, Some(&k("me"))));
    b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(b.ids(), ["p"]);
}

#[test]
fn signing_out_during_a_create_leaves_a_device_playlist_its_answer_cannot_touch() {
    for remote in [Some(k("s1")), None] {
        let mut b = Bench::new();
        let ticket = b.creating("p");
        assert!(b.book.create_sent(ticket, Some(&k("me"))));
        b.book.signed_out(&[SERVER]);
        let staged = b.book.clear(Some(SERVER), &Origins::default());
        b.save(staged);
        let answered = b
            .book
            .create_answered(ticket, &k("p"), remote.as_ref(), Some(&k("failed")));
        assert_eq!(answered, None);
        assert_eq!(b.get("p").source, Source::Local);
        assert_eq!(b.get("p").error, None);
    }
}

#[test]
fn a_create_landing_just_after_the_sign_out_does_not_lose_the_playlist() {
    let mut b = Bench::new();
    let ticket = b.creating("p");
    assert!(b.book.create_sent(ticket, Some(&k("me"))));
    // Bound now, the sign-out waiting its turn would drop it.
    b.book.signed_out(&[SERVER]);
    let landed = b
        .book
        .create_answered(ticket, &k("p"), Some(&k("s1")), None);
    assert_eq!(landed, None);
    let staged = b.book.clear(Some(SERVER), &Origins::default());
    b.save(staged);
    assert_eq!(b.get("p").source, Source::Local);
}

#[test]
fn a_create_orphaned_by_a_sign_out_stays_on_its_server() {
    let mut b = Bench::new();
    let ticket = b.creating("p");
    assert!(b.book.create_sent(ticket, Some(&k("me"))));
    b.book.signed_out(&[SERVER]);
    let staged = b.book.delete(&k("p"));
    b.save(staged);
    // Even with the same account back.
    let orphan = b.book.create_orphaned(ticket, &k("s1"), Some(&k("me")));
    assert_eq!(orphan, None);
}

#[test]
fn one_deleted_during_its_create_is_deleted_there_too() {
    let mut b = Bench::new();
    let ticket = b.creating("p");
    assert!(b.book.create_sent(ticket, Some(&k("me"))));
    let staged = b.book.delete(&k("p"));
    b.save(staged);
    let remote = k("s1");
    let answered = b.book.create_answered(ticket, &k("p"), Some(&remote), None);
    assert_eq!(answered, None);
    // Not through another account's session.
    let theirs = b.book.create_orphaned(ticket, &remote, Some(&k("you")));
    assert_eq!(theirs, None);
    let delete = b.book.create_orphaned(ticket, &remote, Some(&k("me")));
    b.create_over("p", ticket);
    // A refresh that still lists it doesn't bring it back.
    let refresh = b.asked();
    b.book.delete_settled(delete.unwrap());
    b.land(refresh, vec![listed("s1", "p", &[])], &[]);
    assert!(b.ids().is_empty());
    assert!(b.book.idle());
}

// Pushes.

#[test]
fn an_edit_is_only_sent_to_its_own_account_and_once_it_has_a_server_copy() {
    let mut b = Bench::new();
    let (me, you) = (k("me"), k("you"));
    let ticket = b.creating("p");
    // It waits behind the create for the id that brings.
    assert!(b.book.queues(&k("p"), Push::Songs, Some(&me), true));
    assert!(b.book.queues(&k("p"), Push::Rename, Some(&me), true));
    assert!(!b.book.queues(&k("p"), Push::Rename, Some(&me), false));
    assert!(!b.book.queues(&k("p"), Push::Reorder, Some(&me), true));
    assert_eq!(b.book.sends(&k("p"), Some(&me), true), None);
    b.create_over("p", ticket);

    b.synced("q", "s2");
    assert_eq!(b.book.sends(&k("q"), Some(&me), true), Some(k("s2")));
    assert_eq!(b.book.sends(&k("q"), Some(&you), true), None);
    assert_eq!(b.book.sends(&k("q"), None, true), None);

    b.device("d", &[]);
    assert!(!b.book.queues(&k("d"), Push::Songs, Some(&me), true));
}

#[test]
fn a_push_that_lands_does_not_hide_one_that_failed() {
    let mut b = Bench::new();
    b.synced("p", "s1");
    let staged = b.book.push_answered(&k("p"), Some(k("offline")));
    b.save(staged);
    let staged = b.book.push_answered(&k("p"), None);
    b.save(staged);
    assert_eq!(b.get("p").state, SyncState::SyncFailed);
    assert_eq!(b.get("p").error, Some(k("offline")));
    // A refresh reconciles it.
    b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(b.get("p").state, SyncState::Synced);
}

#[test]
fn an_answer_from_before_a_push_landed_does_not_undo_it() {
    for failed_before in [false, true] {
        let mut b = Bench::new();
        b.synced("p", "s1");
        if failed_before {
            let staged = b.book.push_answered(&k("p"), Some(k("offline")));
            b.save(staged);
        }
        b.add("p", &["a"]);
        b.book.push_queued(&k("p"));
        let refresh = b.asked();
        let staged = b.book.push_answered(&k("p"), None);
        b.save(staged);
        b.book.push_ended(&k("p"));
        b.land(refresh, vec![listed("s1", "p", &[])], &[]);
        assert_eq!(b.get("p").tracks, ks(&["a"]));
    }
}

#[test]
fn an_answer_during_a_push_keeps_the_edit() {
    let mut b = Bench::new();
    b.synced("p", "s1");
    b.add("p", &["a"]);
    b.book.push_queued(&k("p"));
    b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(b.get("p").tracks, ks(&["a"]));
}

// Refreshing.

#[test]
fn what_a_server_lists_is_taken_and_what_it_no_longer_lists_goes() {
    let mut b = Bench::new();
    b.device("d", &["a"]);
    let (outcome, _) = b.refreshed(vec![listed("s1", "One", &["a"]), listed("s2", "Two", &[])]);
    assert_eq!(outcome, Outcome::Synced(2));
    assert_eq!(b.ids(), ["d", "i1", "i2"]);
    b.refreshed(vec![listed("s1", "Renamed", &["b", "a"])]);
    assert_eq!(b.ids(), ["d", "i1"]);
    assert_eq!(b.get("i1").name, k("Renamed"));
    assert_eq!(b.get("i1").tracks, ks(&["b", "a"]));
    assert_eq!(b.get("i1").owner, Some(k("me")));
}

#[test]
fn an_answer_that_changes_nothing_stages_nothing() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "One", &["a"])]);
    let ticket = b.asked();
    let same = Some((vec![listed("s1", "One", &["a"])], vec![]));
    b.book.answered(ticket, SERVER, same);
    let me = k("me");
    let staged = b.book.merge(ticket, SERVER, Some(&me), &Origins::default());
    assert_eq!(staged, None);
}

#[test]
fn one_listed_but_unreadable_is_kept_and_reported() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "One", &["a"])]);
    let ticket = b.asked();
    let (outcome, _) = b.land(ticket, vec![], &["s1"]);
    assert_eq!(outcome, Outcome::Failed);
    assert_eq!(b.get("i1").tracks, ks(&["a"]));
}

#[test]
fn a_server_that_cannot_be_reached_changes_nothing() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "One", &["a"])]);
    let ticket = b.asked();
    b.book.answered(ticket, SERVER, None);
    let me = k("me");
    let staged = b.book.merge(ticket, SERVER, Some(&me), &Origins::default());
    assert_eq!(staged, None);
    assert_eq!(b.book.merged(ticket).0, Outcome::Failed);
}

#[test]
fn what_the_listener_did_during_a_refresh_wins() {
    let mut b = Bench::new();
    let first = vec![
        listed("s1", "Edited", &["a"]),
        listed("s2", "Deleted", &["a"]),
        listed("s3", "Untouched", &["a"]),
    ];
    b.refreshed(first.clone());
    let refresh = b.asked();
    b.add("i1", &["b"]);
    let staged = b.book.delete(&k("i2"));
    b.save(staged);
    b.synced("new", "s4");
    let mut answer = first;
    answer[2].tracks = ks(&["c"]);
    b.land(refresh, answer, &[]);
    assert_eq!(b.ids(), ["i1", "i3", "new"]);
    assert_eq!(b.get("i1").tracks, ks(&["a", "b"]));
    assert_eq!(b.get("i3").tracks, ks(&["c"]));
}

#[test]
fn a_deleted_playlist_comes_back_only_if_its_server_still_has_it_later() {
    let mut b = Bench::new();
    b.synced("p", "s1");
    let me = k("me");
    let staged = b.book.delete(&k("p"));
    b.save(staged);
    let delete = b
        .book
        .delete_sent(SERVER, Some(&me), Some(&k("s1")), Some(&me))
        .unwrap();
    // Asked while the delete is out.
    b.refreshed(vec![listed("s1", "p", &[])]);
    assert!(b.ids().is_empty());
    b.book.delete_settled(delete);
    b.refreshed(vec![listed("s1", "p", &[])]);
    assert_eq!(b.ids(), ["i1"]);
}

#[test]
fn a_server_delete_goes_to_its_own_account_only() {
    let mut b = Bench::new();
    let (me, you, s1) = (k("me"), k("you"), k("s1"));
    let mut sent = |source, owner, remote, account| {
        b.book.delete_sent(source, owner, remote, account).is_some()
    };
    assert!(sent(SERVER, Some(&me), Some(&s1), Some(&me)));
    assert!(!sent(SERVER, Some(&me), Some(&s1), Some(&you)));
    assert!(!sent(SERVER, Some(&me), Some(&s1), None));
    assert!(!sent(SERVER, None, Some(&s1), None));
    assert!(!sent(SERVER, Some(&me), None, Some(&me)));
    assert!(!sent(Source::Local, None, Some(&s1), None));
}

#[test]
fn a_refresh_joins_one_that_asks_the_same_accounts() {
    let mut b = Bench::new();
    let ask = |account: &str| vec![(SERVER, Some(k(account)))];
    let (first, _) = b.book.refresh(ask("me"));
    assert_eq!(b.book.refresh(ask("me")), (first, true));
    // Not after a sign-in as someone else, nor after a sign-out.
    let (second, joined) = b.book.refresh(ask("you"));
    assert!(!joined && second != first);
    b.book.signed_out(&[SERVER]);
    let (third, joined) = b.book.refresh(ask("you"));
    assert!(!joined);
    b.book.refresh_ended(third);
    assert!(!b.book.refresh(ask("you")).1);
}

#[test]
fn an_older_answer_landing_last_does_not_undo_a_newer_one() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "One", &["a"])]);
    let me = k("me");
    let older = b.asked();
    let jellyfin = (Source::Jellyfin, Some(k("me")));
    let (newer, joined) = b.book.refresh(vec![jellyfin, (SERVER, Some(me.clone()))]);
    assert!(!joined);
    assert!(b.book.asks(newer, SERVER, Some(&me)));
    b.land(newer, vec![listed("s1", "One", &["a", "b"])], &[]);
    b.land(older, vec![listed("s1", "One", &["a"])], &[]);
    assert_eq!(b.get("i1").tracks, ks(&["a", "b"]));
    assert!(b.book.idle());
}

#[test]
fn a_newer_answer_replaces_what_the_older_one_set() {
    let mut b = Bench::new();
    b.refreshed(vec![listed("s1", "One", &["a"])]);
    let me = k("me");
    let older = b.asked();
    let jellyfin = (Source::Jellyfin, Some(k("me")));
    let (newer, _) = b.book.refresh(vec![jellyfin, (SERVER, Some(me.clone()))]);
    assert!(b.book.asks(newer, SERVER, Some(&me)));
    b.land(older, vec![listed("s1", "One", &["b"])], &[]);
    b.land(newer, vec![listed("s1", "One", &["c"])], &[]);
    assert_eq!(b.get("i1").tracks, ks(&["c"]));
}

// Accounts.

#[test]
fn signing_out_drops_the_server_s_playlists_and_its_answer_out() {
    let mut b = Bench::new();
    b.device("d", &[]);
    b.synced("p", "s1");
    b.failed_create("only here");
    let refresh = b.asked();
    b.book.signed_out(&[SERVER]);
    let staged = b.book.clear(Some(SERVER), &Origins::default());
    b.save(staged);
    assert_eq!(b.ids(), ["d", "only here"]);
    assert_eq!(b.get("only here").source, Source::Local);
    let (outcome, _) = b.land(refresh, vec![listed("s1", "p", &[])], &[]);
    assert_eq!(outcome, Outcome::NotConfigured);
    assert_eq!(b.ids(), ["d", "only here"]);
    assert_eq!(b.book.clear(Some(SERVER), &Origins::default()), None);
}

#[test]
fn one_kept_from_an_account_that_is_gone_still_names_that_account_s_songs() {
    let mut b = Bench::new();
    b.failed_create("p");
    b.add("p", &["subsonic:1", "/a.flac"]);
    b.book.signed_out(&[SERVER]);
    let staged = b.book.clear(None, &subsonic_at("you"));
    b.save(staged);
    assert_eq!(b.get("p").origins, [(k("subsonic:1"), k("me"))]);
}

#[test]
fn another_account_s_refresh_drops_the_previous_one_s_playlists() {
    let mut b = Bench::new();
    b.synced("p", "s1");
    b.failed_create("q");
    b.account = Some(k("you"));
    b.refreshed(vec![listed("s1", "Theirs", &[])]);
    assert_eq!(b.ids(), ["q", "i1"]);
    assert_eq!(b.get("q").source, Source::Local);
    assert_eq!(b.get("i1").owner, Some(k("you")));
}

#[test]
fn an_answer_to_an_account_that_left_is_dropped() {
    let mut b = Bench::new();
    let refresh = b.asked();
    b.account = Some(k("you"));
    b.land(refresh, vec![listed("s1", "Theirs", &[])], &[]);
    assert!(b.ids().is_empty());
}

#[test]
fn a_server_signed_out_of_while_another_answered_is_not_asked() {
    let mut b = Bench::new();
    let me = k("me");
    let both = vec![
        (Source::Jellyfin, Some(me.clone())),
        (SERVER, Some(me.clone())),
    ];
    let (ticket, _) = b.book.refresh(both);
    assert!(b.book.asks(ticket, Source::Jellyfin, Some(&me)));
    b.book.signed_out(&[SERVER]);
    assert!(!b.book.asks(ticket, SERVER, Some(&me)));
    assert!(!b.book.asks(ticket, SERVER, None));
}
