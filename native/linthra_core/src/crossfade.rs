//! Crossfade: whether a song fades into the next one, for how long, and how
//! loud each of the two is meanwhile.

/// The longest crossfade the listener can ask for.
pub const MAX_SECONDS: i32 = 12;

/// Less than this is a cut with a bump in it, not a fade.
const SHORTEST_US: i64 = 1_000_000;

/// The most the position moves between two looks at it while a song plays. A
/// bigger step is a seek.
const STEP_US: i64 = 2_000_000;

/// What has to be known about a song to say how it meets another.
#[derive(Clone, Debug, Default)]
pub struct Song {
    /// 0 when it isn't known.
    pub duration_us: i64,
    pub album_id: Option<String>,
    pub album: Option<String>,
    pub disc: Option<i32>,
    pub number: Option<i32>,
    /// Read from an audio CD.
    pub on_cd: bool,
}

/// A saved or chosen length as one that can be played.
pub fn seconds(wanted: i64) -> i32 {
    wanted.clamp(0, MAX_SECONDS.into()) as i32
}

/// How long `playing` fades into `next`, or None for a normal change of song.
///
/// Two songs that follow each other on their album were made to be heard that
/// way, so they never fade. And neither song gives up more than half of
/// itself, so that a fade is over before the next one begins.
///
/// Two songs on a CD never fade either: a drive reads one place at a time, and
/// going back and forth between the two would leave gaps in both.
pub fn length_us(wanted_seconds: i32, playing: &Song, next: &Song) -> Option<i64> {
    if playing.duration_us <= 0 || goes_on(playing, next) || (playing.on_cd && next.on_cd) {
        return None;
    }
    let mut length = i64::from(seconds(wanted_seconds.into())) * 1_000_000;
    length = length.min(playing.duration_us / 2);
    if next.duration_us > 0 {
        length = length.min(next.duration_us / 2);
    }
    (length >= SHORTEST_US).then_some(length)
}

/// Whether `next` comes right after `playing` on the same album. Songs of one
/// album without their numbers count as if it did.
fn goes_on(playing: &Song, next: &Song) -> bool {
    let same_album = match (&playing.album_id, &next.album_id) {
        (Some(a), Some(b)) => a == b,
        _ => match (&playing.album, &next.album) {
            (Some(a), Some(b)) => !a.is_empty() && a == b,
            _ => false,
        },
    };
    same_album
        && match (playing.number, next.number) {
            (Some(a), Some(b)) => playing.disc == next.disc && a.checked_add(1) == Some(b),
            _ => true,
        }
}

/// Whether the song played its way into its last `length_us` between the two
/// positions. A seek into them doesn't count: whoever goes there wants to hear
/// the end.
pub fn begins(before_us: i64, now_us: i64, duration_us: i64, length_us: i64) -> bool {
    let at = duration_us.saturating_sub(length_us);
    before_us < at
        && at <= now_us
        && now_us < duration_us
        && now_us.saturating_sub(before_us) <= STEP_US
}

/// How loud the song that ends and the one that starts are, 0 to 1 each.
///
/// The two always add up to 1. The sound server adds the songs together, so
/// anything more could distort when both are loud.
pub fn levels(elapsed_us: i64, length_us: i64) -> (f64, f64) {
    if length_us <= 0 {
        return (0.0, 1.0);
    }
    let done = (elapsed_us as f64 / length_us as f64).clamp(0.0, 1.0);
    (1.0 - done, done)
}

#[cfg(test)]
mod tests {
    use super::*;

    const S: i64 = 1_000_000;

    fn song(duration_s: i64, album: &str, number: Option<i32>) -> Song {
        Song {
            duration_us: duration_s * S,
            album: Some(album.to_owned()),
            number,
            ..Song::default()
        }
    }

    #[test]
    fn two_unrelated_songs_fade_for_as_long_as_asked() {
        let (a, b) = (song(200, "A", Some(1)), song(180, "B", Some(2)));
        assert_eq!(length_us(5, &a, &b), Some(5 * S));
        assert_eq!(length_us(0, &a, &b), None);
        assert_eq!(length_us(-3, &a, &b), None);
        assert_eq!(length_us(i32::MAX, &a, &b), Some(12 * S));
    }

    #[test]
    fn an_album_in_order_never_fades() {
        let first = song(200, "A", Some(1));
        assert_eq!(length_us(5, &first, &song(200, "A", Some(2))), None);
        // Shuffled, it is a playlist like any other.
        assert!(length_us(5, &first, &song(200, "A", Some(3))).is_some());
        assert!(length_us(5, &song(200, "A", Some(2)), &first).is_some());
        // Nothing says they don't follow each other.
        assert_eq!(length_us(5, &first, &song(200, "A", None)), None);
        // No album is not the same album.
        let single = song(200, "", None);
        assert!(length_us(5, &single, &single).is_some());
    }

    #[test]
    fn an_album_is_its_id_when_there_is_one() {
        let with_id = |id: &str, number| Song {
            album_id: Some(id.to_owned()),
            ..song(200, "Greatest Hits", Some(number))
        };
        assert!(length_us(5, &with_id("x", 1), &with_id("y", 2)).is_some());
        assert_eq!(length_us(5, &with_id("x", 1), &with_id("x", 2)), None);
    }

    #[test]
    fn another_disc_does_not_go_on() {
        let disc = |disc, number| Song {
            disc: Some(disc),
            ..song(200, "A", Some(number))
        };
        assert!(length_us(5, &disc(1, 1), &disc(2, 2)).is_some());
        assert_eq!(length_us(5, &disc(2, 1), &disc(2, 2)), None);
        assert!(length_us(5, &disc(1, i32::MAX), &disc(1, i32::MIN)).is_some());
    }

    #[test]
    fn a_drive_is_never_asked_for_two_songs_at_once() {
        let on_cd = |number| Song {
            on_cd: true,
            ..song(200, "A", Some(number))
        };
        assert_eq!(length_us(5, &on_cd(1), &on_cd(7)), None);
        let elsewhere = song(200, "B", Some(3));
        assert!(length_us(5, &on_cd(1), &elsewhere).is_some());
        assert!(length_us(5, &elsewhere, &on_cd(1)).is_some());
    }

    #[test]
    fn a_short_song_keeps_half_of_itself() {
        let long = song(200, "A", None);
        assert_eq!(length_us(12, &song(8, "B", None), &long), Some(4 * S));
        assert_eq!(length_us(12, &long, &song(8, "B", None)), Some(4 * S));
        assert_eq!(length_us(12, &long, &song(1, "B", None)), None);
        // The next song's length may not be known. This one's has to be.
        assert_eq!(length_us(12, &long, &song(0, "B", None)), Some(12 * S));
        assert_eq!(length_us(12, &song(0, "B", None), &long), None);
    }

    #[test]
    fn it_begins_once_the_song_plays_into_its_end() {
        let begins = |before, now| begins(before * S / 10, now * S / 10, 100 * S, 5 * S);
        assert!(begins(949, 951));
        assert!(begins(949, 950));
        assert!(!begins(900, 902));
        assert!(!begins(951, 953), "already in it");
        assert!(!begins(300, 960), "a seek into it");
        assert!(!begins(960, 951), "a seek back");
        assert!(!begins(949, 1000), "over");
    }

    #[test]
    fn the_two_never_add_up_to_more_than_one_song() {
        for elapsed in -10..=60 {
            let (out, into) = levels(elapsed * S / 10, 5 * S);
            assert!((0.0..=1.0).contains(&out) && (0.0..=1.0).contains(&into));
            assert!(out + into <= 1.0 + f64::EPSILON);
        }
        assert_eq!(levels(0, 5 * S), (1.0, 0.0));
        assert_eq!(levels(5 * S, 5 * S), (0.0, 1.0));
        assert_eq!(levels(0, 0), (0.0, 1.0));
    }
}
