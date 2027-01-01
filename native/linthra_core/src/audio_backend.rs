//! The sound system libmpv plays through on Linux. Whichever is asked for is
//! only tried first: the others follow, each once, so a choice that stops
//! working never leaves the player silent for good.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Backend {
    /// libmpv's own order.
    Auto,
    PipeWire,
    PulseAudio,
    Alsa,
}

/// The ones to choose from, in the order libmpv tries them by itself.
const KNOWN: [Backend; 3] = [Backend::PipeWire, Backend::PulseAudio, Backend::Alsa];

impl Backend {
    /// What libmpv calls it. None for [`Backend::Auto`].
    fn driver(self) -> Option<&'static str> {
        match self {
            Self::Auto => None,
            Self::PipeWire => Some("pipewire"),
            Self::PulseAudio => Some("pulse"),
            Self::Alsa => Some("alsa"),
        }
    }
}

/// The name saved for it, and read back by [`from_name`].
pub fn name(backend: Backend) -> &'static str {
    backend.driver().unwrap_or("auto")
}

/// A saved choice. Anything unknown is [`Backend::Auto`].
pub fn from_name(name: &str) -> Backend {
    KNOWN
        .into_iter()
        .find(|b| b.driver() == Some(name))
        .unwrap_or(Backend::Auto)
}

/// The choices this build has, or none if there is nothing to choose. The
/// Flatpak's libmpv has no PipeWire output: it reaches PipeWire through its
/// PulseAudio side.
pub fn offered(flatpak: bool) -> Vec<Backend> {
    std::iter::once(Backend::Auto)
        .chain(KNOWN)
        .filter(|b| !(flatpak && *b == Backend::PipeWire))
        .collect()
}

/// libmpv's `ao`: the drivers to try, in order. Empty is its own order.
///
/// A device (`pulse/alsa_output...`) names its driver. Without a list libmpv
/// would try that one alone.
pub fn drivers(backend: Backend, device: &str) -> String {
    let of_device = device.split_once('/').map(|(driver, _)| driver);
    let Some(first) = backend.driver().or(of_device).filter(|d| is_driver(d)) else {
        return String::new();
    };
    let mut list = vec![first];
    list.extend(
        KNOWN
            .iter()
            .filter_map(|b| b.driver())
            .filter(|d| *d != first),
    );
    list.join(",")
}

/// A name that stays one entry in libmpv's list.
fn is_driver(name: &str) -> bool {
    !name.is_empty() && name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
}

/// Whether `device` can be played to through `backend`. The system default
/// can through any.
pub fn reaches(backend: Backend, device: &str) -> bool {
    match (backend.driver(), device.split_once('/')) {
        (Some(driver), Some((of_device, _))) => driver == of_device,
        _ => true,
    }
}

/// Whether libmpv plays through another driver than the one chosen.
pub fn fell_back(backend: Backend, in_use: &str) -> bool {
    !in_use.is_empty() && backend.driver().is_some_and(|d| d != in_use)
}

#[cfg(test)]
mod tests {
    use super::*;
    use Backend::*;

    #[test]
    fn automatic_leaves_it_to_libmpv() {
        assert_eq!(drivers(Auto, "auto"), "");
        assert_eq!(drivers(Auto, ""), "");
    }

    #[test]
    fn a_choice_comes_first_and_the_others_follow_once() {
        assert_eq!(drivers(PipeWire, "auto"), "pipewire,pulse,alsa");
        assert_eq!(drivers(PulseAudio, "auto"), "pulse,pipewire,alsa");
        assert_eq!(drivers(Alsa, "auto"), "alsa,pipewire,pulse");
        // Another system's device doesn't bring its own back.
        assert_eq!(drivers(Alsa, "pulse/speakers"), "alsa,pipewire,pulse");
    }

    #[test]
    fn a_device_alone_still_has_the_others_behind_it() {
        assert_eq!(drivers(Auto, "pulse/speakers"), "pulse,pipewire,alsa");
        assert_eq!(drivers(Auto, "jack/system"), "jack,pipewire,pulse,alsa");
    }

    #[test]
    fn an_odd_device_adds_nothing_to_the_list() {
        assert_eq!(drivers(Auto, "a,b:c=d/e"), "");
        assert_eq!(drivers(Auto, "/hw"), "");
        assert_eq!(drivers(PulseAudio, "a,b/c"), "pulse,pipewire,alsa");
    }

    #[test]
    fn names_are_read_back() {
        for backend in offered(false) {
            assert_eq!(from_name(name(backend)), backend);
        }
        assert_eq!(from_name("oss"), Auto);
        assert_eq!(from_name(""), Auto);
    }

    #[test]
    fn the_flatpak_has_no_pipewire_of_its_own() {
        assert_eq!(offered(false), [Auto, PipeWire, PulseAudio, Alsa]);
        assert_eq!(offered(true), [Auto, PulseAudio, Alsa]);
    }

    #[test]
    fn devices_go_with_their_sound_system() {
        assert!(reaches(Auto, "alsa/hw:0"));
        assert!(reaches(Alsa, "alsa/hw:0"));
        assert!(!reaches(Alsa, "pulse/speakers"));
        assert!(reaches(Alsa, "auto"));
    }

    #[test]
    fn a_fallback_is_only_one_from_a_choice() {
        assert!(fell_back(Alsa, "pulse"));
        assert!(!fell_back(Alsa, "alsa"));
        assert!(!fell_back(Auto, "alsa"));
        // Nothing plays.
        assert!(!fell_back(Alsa, ""));
    }
}
