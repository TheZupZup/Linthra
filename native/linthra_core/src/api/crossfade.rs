//! Crossfade for Dart (`crossfade`): whether a song fades into the next, for
//! how long, and how loud the two are meanwhile. After a panic nothing fades.

use flutter_rust_bridge::frb;

use crate::crossfade;
use crate::ffi::fail_safe;

/// A song as far as a crossfade cares. `duration_us` is 0 when unknown.
pub struct CrossfadeSong {
    pub duration_us: i64,
    pub album_id: Option<String>,
    pub album: Option<String>,
    pub disc: Option<i32>,
    pub number: Option<i32>,
    /// Read from an audio CD.
    pub on_cd: bool,
}

/// How loud the song that ends and the one that starts are, 0 to 1.
pub struct CrossfadeLevels {
    pub outgoing: f64,
    pub incoming: f64,
}

#[frb(sync)]
pub fn crossfade_max_seconds() -> i32 {
    crossfade::MAX_SECONDS
}

/// A saved or chosen length as one that can be played. 0 is off.
#[frb(sync)]
pub fn crossfade_seconds(wanted: i64) -> i32 {
    crossfade::seconds(wanted)
}

/// How long `playing` fades into `next`, or None for a normal change.
#[frb(sync)]
pub fn crossfade_length_us(
    seconds: i32,
    playing: CrossfadeSong,
    next: CrossfadeSong,
) -> Option<i64> {
    fail_safe(
        || crossfade::length_us(seconds, &playing.core(), &next.core()),
        || None,
    )
}

/// Whether the song played its way to where the fade starts between the two
/// positions.
#[frb(sync)]
pub fn crossfade_begins(before_us: i64, now_us: i64, duration_us: i64, length_us: i64) -> bool {
    crossfade::begins(before_us, now_us, duration_us, length_us)
}

#[frb(sync)]
pub fn crossfade_levels(elapsed_us: i64, length_us: i64) -> CrossfadeLevels {
    let (outgoing, incoming) = crossfade::levels(elapsed_us, length_us);
    CrossfadeLevels { outgoing, incoming }
}

impl CrossfadeSong {
    fn core(self) -> crossfade::Song {
        crossfade::Song {
            duration_us: self.duration_us,
            album_id: self.album_id,
            album: self.album,
            disc: self.disc,
            number: self.number,
            on_cd: self.on_cd,
        }
    }
}
