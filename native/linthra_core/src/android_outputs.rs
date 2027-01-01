//! The outputs Android lists, as the listener chooses among them.
//!
//! Android numbers its outputs anew each time one is plugged in, so a choice
//! is kept by what the output is, and by its name where there can be several.

/// An output Android can play to: its number until it is unplugged, and the
/// name its choice is kept by.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Output {
    pub number: i32,
    pub id: String,
    /// What it calls itself, or empty where that says nothing (the phone's
    /// own speaker carries the phone's name).
    pub name: String,
}

/// `AudioDeviceInfo`'s types a song can be sent to. Not in there: what calls,
/// ringtones, other apps and Cast use.
fn kind(device_type: i32) -> Option<&'static str> {
    Some(match device_type {
        2 => "speaker",
        3 | 4 => "wired",
        5 | 6 => "line",
        8 | 26 | 27 => "bluetooth",
        9 | 10 | 29 => "hdmi",
        11 | 12 | 22 => "usb",
        13 | 31 => "dock",
        23 => "hearing-aid",
        _ => return None,
    })
}

/// The outputs to choose from, out of Android's `(number, type, name)`. One
/// it lists twice, such as headphones with two Bluetooth profiles, is there
/// once.
pub fn outputs(listed: &[(i32, i32, String)]) -> Vec<Output> {
    let mut outputs: Vec<Output> = Vec::new();
    for (number, device_type, product) in listed {
        let Some(kind) = kind(*device_type) else {
            continue;
        };
        let name = match kind {
            "bluetooth" | "usb" | "hearing-aid" => product_name(product),
            _ => "",
        };
        let id = if name.is_empty() {
            format!("android/{kind}")
        } else {
            format!("android/{kind}/{name}")
        };
        if outputs.iter().all(|output| output.id != id) {
            outputs.push(Output {
                number: *number,
                id,
                name: name.to_owned(),
            });
        }
    }
    outputs
}

/// Android puts "USB-Audio - " before the name a USB device gives itself.
fn product_name(product: &str) -> &str {
    let name = product.trim();
    name.strip_prefix("USB-Audio -").unwrap_or(name).trim()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn of(listed: &[(i32, i32, &str)]) -> Vec<(i32, String, String)> {
        let listed: Vec<_> = listed
            .iter()
            .map(|(number, kind, name)| (*number, *kind, (*name).to_owned()))
            .collect();
        outputs(&listed)
            .into_iter()
            .map(|o| (o.number, o.id, o.name))
            .collect()
    }

    #[test]
    fn a_phone_with_everything_plugged_in() {
        let listed = of(&[
            (1, 1, "Pixel 7"), // earpiece
            (2, 2, "Pixel 7"),
            (5, 18, "Pixel 7"),    // telephony
            (20, 7, "WH-1000XM4"), // Bluetooth for calls
            (21, 8, "WH-1000XM4"),
            (30, 11, "USB-Audio - FiiO K3"),
            (31, 4, "Pixel 7"),
        ]);
        let ids: Vec<&str> = listed.iter().map(|o| o.1.as_str()).collect();
        assert_eq!(
            ids,
            [
                "android/speaker",
                "android/bluetooth/WH-1000XM4",
                "android/usb/FiiO K3",
                "android/wired",
            ]
        );
        assert_eq!(
            listed[2],
            (30, "android/usb/FiiO K3".into(), "FiiO K3".into())
        );
        assert_eq!(listed[0].2, "", "the speaker isn't called Pixel 7");
    }

    #[test]
    fn a_choice_outlives_android_numbering_it_anew() {
        let before = of(&[(30, 22, "USB-Audio - FiiO K3")]);
        let after = of(&[(47, 22, "USB-Audio - FiiO K3")]);
        assert_eq!(before[0].1, after[0].1);
        assert_eq!(after[0].0, 47);
    }

    #[test]
    fn two_profiles_of_one_pair_of_headphones_are_one_output() {
        assert_eq!(of(&[(1, 8, "Buds"), (2, 26, "Buds")]).len(), 1);
        assert_eq!(of(&[(1, 8, "Buds"), (2, 8, "Car")]).len(), 2);
    }

    #[test]
    fn one_without_a_name_still_has_an_id() {
        assert_eq!(of(&[(9, 11, "  ")])[0].1, "android/usb");
        assert_eq!(of(&[(9, 11, "USB-Audio - ")])[0].1, "android/usb");
    }

    #[test]
    fn types_it_does_not_know_are_left_out() {
        assert!(of(&[(1, 0, "x"), (2, 9999, "x"), (3, -1, "x")]).is_empty());
    }
}
