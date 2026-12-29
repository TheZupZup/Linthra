//! Playlists as the programs that write them do.

use std::io::Cursor;

use super::super::client::File;
use super::super::multistatus::Resource;
use super::*;

fn path(encoded: &str) -> DavPath {
    DavPath::parse(encoded).unwrap()
}

fn uris(songs: &[&str]) -> Vec<String> {
    let uri = |song: &&str| format!("{SCHEME}{}", path(song).as_str());
    songs.iter().map(uri).collect()
}

const LIBRARY: [&str; 11] = [
    "Music/Bon Iver/For Emma/01 Flume.flac",
    "Music/Bon Iver/For Emma/02 Lump Sum.flac",
    "Music/Björk/Debut/01 Human Behaviour.mp3",
    "Music/AC%2FDC/Live/01.mp3",
    "Music/Other/Live/01.mp3",
    "Music/100%25/50%25 off.mp3",
    "Music/loose.mp3",
    "Music/Case/Song.mp3",
    "Music/Case/song.mp3",
    "Music/Two/a%2520b.mp3",
    "Music/Two/a%20b.mp3",
];

/// Which song `line` is, in a playlist in `Music/Playlists`.
fn found(line: &str) -> Option<String> {
    let library = uris(&LIBRARY);
    let at = path("Music/Playlists/Best%20of.m3u8");
    let playlist = read(
        &at,
        line,
        &library,
        &path("Music"),
        "https://nas.example/dav",
    );
    assert_eq!(playlist.songs.len() + playlist.missing, 1, "{line}");
    let song = playlist.songs.first()?;
    Some(path(song.strip_prefix(SCHEME).unwrap()).label())
}

#[test]
fn an_entry_is_found_however_it_was_written() {
    let flume = "Music/Bon Iver/For Emma/01 Flume.flac";
    let human = "Music/Björk/Debut/01 Human Behaviour.mp3";
    for (line, song) in [
        // Next to the music.
        ("../Bon Iver/For Emma/01 Flume.flac", flume),
        ("..\\Bon Iver\\For Emma\\01 Flume.flac", flume),
        ("../Bon%20Iver/For%20Emma/01%20Flume.flac", flume),
        ("./../Bon Iver/./For Emma/01 Flume.flac", flume),
        // From the top of the music, as MPD does.
        ("Bon Iver/For Emma/01 Flume.flac", flume),
        // On the NAS itself, and on a PC.
        ("/volume1/music/Bon Iver/For Emma/01 Flume.flac", flume),
        ("M:\\Bon Iver\\For Emma\\01 Flume.flac", flume),
        ("m:/bon iver/for emma/01 flume.FLAC", flume),
        ("\\\\NAS\\music\\Bon Iver\\For Emma\\01 Flume.flac", flume),
        (
            "file:///mnt/nas/Bon%20Iver/For%20Emma/01%20Flume.flac",
            flume,
        ),
        ("file:///M:/Bon%20Iver/For%20Emma/01%20Flume.flac", flume),
        // A share of one artist's folder.
        ("B:\\For Emma\\01 Flume.flac", flume),
        // An address on this server.
        (
            "http://me@NAS.example:5005/dav/Music/Bon%20Iver/For%20Emma/01%20Flume.flac",
            flume,
        ),
        // An accent in two pieces, as a Mac writes it.
        ("../Bjo\u{308}rk/Debut/01 Human Behaviour.mp3", human),
        // A `%` that is one.
        ("../100%/50% off.mp3", "Music/100%/50% off.mp3"),
        ("../100%25/50%25%20off.mp3", "Music/100%/50% off.mp3"),
        // Both are there: a path is one as it stands, an address isn't.
        ("../Two/a%20b.mp3", "Music/Two/a%20b.mp3"),
        (
            "https://nas.example/dav/Music/Two/a%20b.mp3",
            "Music/Two/a b.mp3",
        ),
        ("../loose.mp3", "Music/loose.mp3"),
        ("/volume1/music/loose.mp3", "Music/loose.mp3"),
        ("../Case/song.mp3", "Music/Case/song.mp3"),
        ("../Case/Song.mp3", "Music/Case/Song.mp3"),
    ] {
        assert_eq!(found(line).as_deref(), Some(song), "{line}");
    }
}

#[test]
fn another_song_is_never_taken_for_it() {
    for line in [
        // Same file name, same folder, another artist.
        "../Gone/Live/01.mp3",
        "../Gone/Debut/01 Human Behaviour.mp3",
        "Live/01.mp3",
        "/volume1/music/Gone/Live/01.mp3",
        // Two could be meant.
        "Z:\\Live\\01.mp3",
        "/volume1/music/Case/SONG.mp3",
        // Only the name is the same.
        "/somewhere/else/loose.mp3",
        "loose.flac",
        "../../../../loose.mp3",
        // The web.
        "http://radio.example/Bon%20Iver/For%20Emma/01%20Flume.flac",
        "http://nas.example",
        "https://",
        "rtsp://nas.example/Bon Iver/For Emma/01 Flume.flac",
        "..",
        "/",
        "C:",
    ] {
        assert_eq!(found(line), None, "{line}");
    }
}

#[test]
fn a_playlist_keeps_its_order_and_counts_what_is_not_there() {
    let text = "\u{feff}#EXTM3U\r\n#PLAYLIST: Sunday \r\n\r\n\
        #EXTINF:219,Bon Iver - Lump Sum\r\n../Bon Iver/For Emma/02 Lump Sum.flac\r\n\
        ../Gone/x.mp3\r\n  ../Bon Iver/For Emma/01 Flume.flac  \r\n";
    let library = uris(&LIBRARY);
    let read = |text: &str| {
        read(
            &path("Music/Playlists/Best%20of.m3u8"),
            text,
            &library,
            &path("Music"),
            "https://nas.example:8443/dav",
        )
    };
    let playlist = read(&decoded(text.into()));
    assert_eq!(playlist.name, "Sunday");
    assert_eq!(playlist.songs, [library[1].clone(), library[0].clone()]);
    assert_eq!(playlist.missing, 1);
    // Without a name of its own it has the file's.
    let unnamed = read("#PLAYLIST:\n");
    assert_eq!((unnamed.name.as_str(), unnamed.missing), ("Best of", 0));
    // What an old Windows player wrote.
    let old = read(&decoded(
        b"..\\Bj\xF6rk\\Debut\\01 Human Behaviour.mp3".to_vec(),
    ));
    assert_eq!(old.songs, [library[2].clone()]);
}

#[test]
fn the_playlists_of_a_folder_are_told_from_its_songs() {
    let child = |name: &str, is_folder| Resource {
        path: path(name),
        is_folder,
        ..Resource::default()
    };
    let listing = Listing {
        children: vec![
            child("b.M3U", false),
            child("A.m3u8", false),
            child("x.m3u", true),
            child("song.mp3", false),
            child("m3u", false),
        ],
        ..Listing::default()
    };
    let names: Vec<String> = in_folder(&listing).iter().map(|p| p.name()).collect();
    assert_eq!(names, ["A.m3u8", "b.M3U"]);
}

struct Shelf(Vec<u8>, Option<u64>);

impl Files for Shelf {
    fn read_file(&self, _: &DavPath, _: u64, _: Option<u64>) -> Result<File, NoFile> {
        Ok(File {
            body: Box::new(Cursor::new(self.0.clone())),
            size: self.1,
            etag: None,
            modified: None,
            content_type: None,
            is_part: false,
        })
    }
}

#[test]
fn half_a_playlist_is_none() {
    let fetch = |bytes: usize, size| fetch(&Shelf(vec![b'a'; bytes], size), &path("a.m3u"));
    assert_eq!(fetch(3, Some(3)), Ok("aaa".into()));
    assert_eq!(fetch(3, None), Ok("aaa".into()));
    assert_eq!(fetch(3, Some(4)), Err(Problem::Unreachable));
    assert_eq!(fetch(LONGEST as usize + 1, None), Err(Problem::BadAnswer));
}

#[test]
fn a_long_playlist_of_a_large_library_keeps_every_song() {
    let songs: Vec<String> = (0..20_000)
        .map(|n| format!("{SCHEME}Music/Artist%20{}/Album/{:02}.mp3", n / 12, n % 12))
        .collect();
    let text: String = (0..20_000)
        .map(|n| format!("/volume1/music/Artist {}/Album/{:02}.mp3\n", n / 12, n % 12))
        .collect();
    let playlist = read(
        &path("a.m3u"),
        &text,
        &songs,
        &path("Music"),
        "https://nas.example/dav",
    );
    assert_eq!(playlist.songs, songs);
}
