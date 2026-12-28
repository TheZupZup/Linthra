//! What a listener expects of albums and artists, one situation per test. The
//! ids themselves are pinned in library_grouping.rs.

use std::collections::HashSet;

use crate::library_grouping::{group, track_ids, GroupingTrack, LibraryGroups};
use crate::library_search::{album_tracks, artist_tracks, page_track_ids, PageTrack};

/// A track named the way Dart hands it over: names already lower-cased.
fn track<'a>(album: &'a str, artist: &'a str) -> GroupingTrack<'a> {
    GroupingTrack {
        album,
        artist,
        ..GroupingTrack::default()
    }
}

fn by<'a>(album: &'a str, artist: &'a str, album_artist: &'a str) -> GroupingTrack<'a> {
    GroupingTrack {
        album_artist,
        ..track(album, artist)
    }
}

fn on<'a>(album_id: &'a str, track: GroupingTrack<'a>) -> GroupingTrack<'a> {
    GroupingTrack { album_id, ..track }
}

/// The number of tracks in each album, in display order.
fn sizes(tracks: &[GroupingTrack]) -> Vec<usize> {
    group(tracks).albums.iter().map(|a| a.track_count).collect()
}

fn album_ids(groups: &LibraryGroups) -> Vec<&str> {
    groups.albums.iter().map(|a| a.id.as_str()).collect()
}

#[test]
fn one_album_is_one_entry_whatever_its_case_and_accents() {
    assert_eq!(sizes(&[track("25", "adele"), track("25", "adele")]), [2]);
    let tagged_twice = [track("takk", "sigur rós"), track("takk", "sigur ros")];
    assert_eq!(sizes(&tagged_twice), [2]);
    let by_album_artist = [by("takk", "a", "sigur rós"), by("takk", "b", "sigur ros")];
    assert_eq!(sizes(&by_album_artist), [2]);
}

#[test]
fn the_same_title_by_two_artists_is_two_albums() {
    let hits = "greatest hits";
    assert_eq!(sizes(&[track(hits, "queen"), track(hits, "abba")]), [1, 1]);
    let album_artists = [by(hits, "x", "queen"), by(hits, "x", "abba")];
    assert_eq!(sizes(&album_artists), [1, 1]);
}

// Issue #281: guests on an album's songs used to split it into one album each.

#[test]
fn issue_281_guests_do_not_split_an_album_the_server_names() {
    let tracks = [
        on("jellyfin:al-1", track("the album", "main feat. guest one")),
        on("jellyfin:al-1", by("the album", "main", "main")),
        on("jellyfin:al-1", track("the album", "main feat. guest two")),
    ];
    let groups = group(&tracks);
    assert_eq!(groups.albums.len(), 1);
    // The album artist labels it, though a guest's credit came first.
    assert_eq!(groups.albums[0].album_artist_track, Some(1));
    // With no album artist anywhere, the first credit does.
    let uncredited = group(&[tracks[0], tracks[2]]);
    assert_eq!(uncredited.albums[0].album_artist_track, None);
    assert_eq!(uncredited.albums[0].artist_track, Some(0));
}

#[test]
fn issue_281_guests_do_not_split_an_album_known_by_its_album_artist() {
    let tracks = [by("lp", "x feat. y", "x"), by("lp", "x feat. z", "x")];
    assert_eq!(sizes(&tracks), [2]);
}

#[test]
fn a_servers_album_id_decides_over_every_name() {
    // An album and its reissue, same names, two ids.
    let reissue = [
        on("jellyfin:1", by("lp", "", "x")),
        on("jellyfin:2", by("lp", "", "x")),
    ];
    assert_eq!(sizes(&reissue), [1, 1]);
    // Two servers that both count from 1.
    let servers = [
        on("jellyfin:1", track("lp", "x")),
        on("subsonic:1", track("lp", "x")),
    ];
    assert_eq!(sizes(&servers), [1, 1]);
    // An id made of spaces is none.
    assert_eq!(sizes(&[on("   ", track("lp", "x")), track("lp", "x")]), [2]);
}

#[test]
fn an_id_an_album_artist_and_an_artist_that_read_alike_stay_apart() {
    let tracks = [
        on("x", track("lp", "")),
        by("lp", "", "x"),
        track("lp", "x"),
    ];
    assert_eq!(sizes(&tracks), [1, 1, 1]);
}

// Issue #682: songs with no album title used to share one Unknown Album, so
// opening one artist's listed and queued everyone's.

#[test]
fn issue_682_each_artist_has_an_unknown_album_of_their_own() {
    let tracks = [
        track("", "artist a"),
        track("  ", "artist a"),
        track("", "artist b"),
        track("", ""),
        track("", ""),
        track("real album", "artist a"),
    ];
    let groups = group(&tracks);
    assert_eq!(groups.albums.len(), 4);
    let album = |i: usize| groups.track_album[i];
    assert_eq!(album(0), album(1));
    assert_eq!(album(3), album(4));
    let distinct: HashSet<u32> = [0, 2, 3, 5].map(album).into();
    assert_eq!(distinct.len(), 4);
    // Artist A has a real album and an unknown one.
    let artist_a = &groups.artists[groups.track_artist[0] as usize];
    assert_eq!((artist_a.album_count, artist_a.track_count), (2, 3));
}

#[test]
fn issue_682_an_artist_spelled_two_ways_has_one_unknown_album() {
    let groups = group(&[track("", "sigur rós"), track("", "sigur ros")]);
    assert_eq!((groups.albums.len(), groups.artists.len()), (1, 1));
}

#[test]
fn issue_682_an_album_really_called_unknown_album_is_not_the_missing_one() {
    let tracks = [
        track("", "artist a"),
        track("unknown album", "artist a"),
        track("unknown album", "artist b"),
        track("", ""),
        track("unknown album", ""),
    ];
    assert_eq!(sizes(&tracks), [1, 1, 1, 1, 1]);
}

#[test]
fn issue_682_a_servers_album_id_still_wins_over_a_missing_title() {
    // Android reports an album id even for a song with no album tag.
    let store = "android-mediastore:7";
    let groups = group(&[
        on(store, track("", "artist a")),
        on(store, track("", "artist b")),
        track("", "artist a"),
    ]);
    assert_eq!(groups.track_album[0], groups.track_album[1]);
    assert_ne!(groups.track_album[0], groups.track_album[2]);
}

#[test]
fn the_order_songs_arrive_in_changes_neither_the_groups_nor_their_order() {
    let mut tracks = vec![
        track("banana", "z"),
        track("apple", "a"),
        track("apple", "b"),
        track("", "a"),
        track("", ""),
        by("hits", "guest", "abba"),
        on("jellyfin:1", track("apple", "a")),
    ];
    let first = group(&tracks);
    let artists: Vec<String> = first.artists.iter().map(|a| a.id.clone()).collect();
    for _ in 0..tracks.len() {
        tracks.rotate_left(1);
        for order in [tracks.clone(), tracks.iter().rev().copied().collect()] {
            let again = group(&order);
            assert_eq!(album_ids(&again), album_ids(&first));
            let ids: Vec<String> = again.artists.iter().map(|a| a.id.clone()).collect();
            assert_eq!(ids, artists);
        }
    }
}

/// Album and artist pages look their songs up with the ids of one track, which
/// have to be the ones the library's groups carry.
#[test]
fn one_track_alone_has_the_ids_its_groups_have() {
    let names = [
        "",
        " ",
        "a",
        "a b",
        "a  b",
        "a|b",
        "ß",
        "ss",
        "σ",
        "𝄞",
        "🎵",
        "unknown album",
    ];
    let mut tracks = Vec::new();
    for album in names {
        for artist in names {
            tracks.push(track(album, artist));
            tracks.push(by(album, "guest", artist));
            tracks.push(on(album, track("lp", artist)));
        }
    }
    let groups = group(&tracks);
    for (i, track) in tracks.iter().enumerate() {
        let (album, artist) = track_ids(&[*track]).remove(0);
        assert_eq!(
            groups.albums[groups.track_album[i] as usize].id, album,
            "{track:?}"
        );
        assert_eq!(
            groups.artists[groups.track_artist[i] as usize].id, artist,
            "{track:?}"
        );
    }
}

fn page<'a>(id: &'a str, disc: Option<i64>, number: Option<i64>) -> PageTrack<'a> {
    PageTrack {
        id,
        title_lower: id,
        album_lower: "lp",
        artist_lower: "a",
        disc,
        track: number,
        ..PageTrack::default()
    }
}

/// The songs of the first track's album, as the album page lists them.
fn album_page<'a>(tracks: &[PageTrack<'a>]) -> Vec<&'a str> {
    let album = &page_track_ids(tracks)[0].0;
    let order = album_tracks(tracks, album);
    order.into_iter().map(|i| tracks[i].id).collect()
}

#[test]
fn a_second_disc_starts_after_the_first_one_ends() {
    // Track numbers start again at 1 on the second disc.
    let mut tracks = vec![
        page("d2t2", Some(2), Some(2)),
        page("d1t1", Some(1), Some(1)),
        page("d2t1", Some(2), Some(1)),
        page("d1t2", Some(1), Some(2)),
    ];
    for _ in 0..4 {
        tracks.rotate_left(1);
        assert_eq!(album_page(&tracks), ["d1t1", "d1t2", "d2t1", "d2t2"]);
    }
}

#[test]
fn numbered_songs_come_before_the_ones_without_a_number() {
    let no_disc = [
        page("no number", None, None),
        page("second", None, Some(2)),
        page("first", None, Some(1)),
    ];
    assert_eq!(album_page(&no_disc), ["first", "second", "no number"]);
    let one_disc = [page("bonus", None, None), page("opener", Some(1), None)];
    assert_eq!(album_page(&one_disc), ["opener", "bonus"]);
}

#[test]
fn issue_682_an_unknown_album_page_lists_its_artists_songs_only() {
    let song = |id, artist_lower| PageTrack {
        id,
        title_lower: id,
        artist_lower,
        ..PageTrack::default()
    };
    let tracks = [
        song("a1", "a"),
        song("b1", "b"),
        song("a2", "a"),
        song("x", ""),
    ];
    assert_eq!(album_page(&tracks), ["a1", "a2"]);
    let ids = page_track_ids(&tracks);
    for i in 0..tracks.len() {
        let own: HashSet<usize> = artist_tracks(&tracks, &ids[i].1).into_iter().collect();
        for listed in album_tracks(&tracks, &ids[i].0) {
            assert!(own.contains(&listed), "{} lists {listed}", tracks[i].id);
        }
    }
}

#[test]
fn two_albums_with_one_title_play_one_after_the_other() {
    // Weezer (Blue) and Weezer (Green), both called "Weezer".
    let song = |album_id, id, number| PageTrack {
        album_id,
        ..page(id, None, Some(number))
    };
    let tracks = [
        song("blue", "blue 1", 1),
        song("green", "green 1", 1),
        song("blue", "blue 2", 2),
        song("green", "green 2", 2),
    ];
    let artist = &page_track_ids(&tracks)[0].1;
    let listed: Vec<&str> = artist_tracks(&tracks, artist)
        .into_iter()
        .map(|i| tracks[i].id)
        .collect();
    assert_eq!(listed, ["blue 1", "blue 2", "green 1", "green 2"]);
}
