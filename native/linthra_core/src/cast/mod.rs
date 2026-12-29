//! Casting to a Chromecast, or anything else that speaks Google Cast, without
//! telling it (or Google) who the user is.
//!
//! [desk] decides what happens when, and [office] has it done. [agent] is who
//! talks to the device: it connects to a receiver, makes it prove it is
//! a genuine Cast device ([device_auth]), starts Google's stock player on it,
//! and hands that player addresses on this device instead of the music
//! server's ([relay]). No Google library or Play Services is involved.
//!
//! docs/features/cast.md says what a receiver does and doesn't learn;
//! docs/design/cast-agent.md how it is checked.

pub mod agent;
#[cfg(test)]
mod agent_test;
mod blanks;
mod certificate;
pub(crate) mod der;
pub mod desk;
#[cfg(test)]
mod desk_test;
mod device_auth;
#[cfg(test)]
mod device_auth_test;
pub mod office;
mod proto;
pub(crate) mod relay;
mod revocation;
pub mod session;
#[cfg(test)]
mod session_test;
#[cfg(test)]
mod testing;
mod wire;

/// What `file` is, by its ending, when a Cast device plays it. For files sent
/// as they are. [blanks] knows its way around each of these, so none of them
/// tells the device what is in its tags.
pub fn type_of(file: &str) -> Option<&'static str> {
    let (_, ending) = file.rsplit_once('.')?;
    Some(match ending.to_ascii_lowercase().as_str() {
        "mp3" => "audio/mpeg",
        "flac" => "audio/flac",
        "ogg" | "oga" | "opus" => "audio/ogg",
        "m4a" | "m4b" | "mp4" => "audio/mp4",
        "aac" => "audio/aac",
        "wav" => "audio/wav",
        _ => return None,
    })
}

#[cfg(test)]
#[test]
fn only_what_a_device_plays_has_a_type() {
    assert_eq!(type_of("webdav:A/B.C/01.FLAC"), Some("audio/flac"));
    assert_eq!(type_of("x.opus"), Some("audio/ogg"));
    for other in ["x.wma", "x.ape", "x.dsf", "x.aiff", "flac", "a.flac/x", ""] {
        assert_eq!(type_of(other), None, "{other}");
    }
}

/// Everything a device can send, and a server's music, for `cast_device` and
/// `cast_file` in `fuzz/fuzz_targets/`. Built only when `cargo fuzz` builds the
/// crate (`--cfg fuzzing`).
#[cfg(fuzzing)]
pub mod fuzz {
    use super::blanks;
    use super::certificate::Certificate;
    use super::device_auth::{self, GOOGLE};
    use super::revocation::{Revoked, SHIPPED_AT};
    use super::session::{Command, Item, Session};

    /// `data` as each thing a stranger gets read before it has proved
    /// anything: its certificate, its proof, its list of revoked devices and
    /// its first bytes.
    pub fn stranger(data: &[u8]) {
        let _ = Certificate::parse(data);
        let _ = Revoked::read(data, GOOGLE.revocation, SHIPPED_AT);
        let peer = GOOGLE.devices[0];
        if let Ok(certificate) = Certificate::parse(peer) {
            let now = certificate.not_after - 1;
            let _ = device_auth::verify(data, &[7; 16], peer, &GOOGLE, now);
        }
        let mut session = Session::new(&GOOGLE, peer.to_vec(), [7; 16], None, 0);
        session.received(data, 1);
        while session.next_event().is_some() {}
    }

    /// `data` as a music file, blanked as the relay does it. Its length says
    /// how much of it is there at first.
    pub fn file(data: &[u8]) {
        let window = data.len() % 97 + 1;
        let mut read = |at: u64, length: usize| {
            let from = usize::try_from(at).unwrap_or(usize::MAX).min(data.len());
            let to = from.saturating_add(length).min(data.len());
            Ok(Some(data[from..to].to_vec()))
        };
        let start = data[..window.min(data.len())].to_vec();
        let size = Some(data.len() as u64);
        let Ok(found) = blanks::find(size, start, &mut read) else {
            return;
        };
        let mut whole = data.to_vec();
        found.apply(0, &mut whole);
        // In pieces it comes out the same.
        for (at, piece) in data.chunks(window * 16).enumerate() {
            let at = at * window * 16;
            let mut piece = piece.to_vec();
            found.apply(at as u64, &mut piece);
            assert_eq!(piece, whole[at..at + piece.len()]);
        }
    }

    /// Each line of `text` as one message from a device that proved itself,
    /// with something to do in between.
    pub fn genuine(text: &str) {
        let mut session = Session::proven(&GOOGLE);
        for (at, line) in text.lines().enumerate() {
            let now = at as u64 * 700;
            session.hear(line, now);
            let item = Item {
                id: at as u64,
                url: "http://phone.test/1".into(),
                ..Item::default()
            };
            let command = match at % 7 {
                0 => Command::Load(item),
                1 => Command::Pause,
                2 => Command::Seek(now),
                3 => Command::Play,
                4 => Command::Load(item),
                5 => Command::Refresh,
                _ => Command::Clear,
            };
            session.command(command, now);
            session.tick(session.deadline());
            let _ = session.take_output();
            while session.next_event().is_some() {}
        }
    }
}
