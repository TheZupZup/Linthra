//! The `versionName` and `versionCode` a release tag stands for.
//!
//! `pubspec.yaml` is what a build ships (docs/distribution/release-process.md
//! §1). This is the rule its `+versionCode` must follow, and the reference the
//! two encoders that run at release time, `scripts/release_preflight.sh` and
//! `scripts/prepare_release_bump.py`, are tested against.
//!
//! A tag is `vMAJOR.MINOR.PATCH`, with an optional `-alpha.N`, `-beta.N` or
//! `-rc.N`; its leading `v` is optional. The name is the tag without the `v`.
//! The code is
//!
//! ```text
//! MAJOR * 10_000_000 + MINOR * 100_000 + PATCH * 1_000 + rank
//! ```
//!
//! where the rank is `N` for an alpha, `300 + N` for a beta, `600 + N` for a
//! release candidate and `999` for a stable release. Each field has its own
//! weight, so a higher version always has a higher code. The bounds keep that
//! true, and the code one Android accepts.

/// The highest `versionCode` Android and Google Play accept.
const MAX_CODE: u64 = 2_100_000_000;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Version {
    /// Such as `0.1.0-alpha.16`.
    pub name: String,
    /// Such as `100016`.
    pub code: u64,
}

/// The version `tag` stands for, or what is wrong with it.
pub fn from_tag(tag: &str) -> Result<Version, String> {
    let malformed = || {
        format!(
            "Malformed release tag \"{tag}\". Expected vMAJOR.MINOR.PATCH with an optional \
             -alpha.N / -beta.N / -rc.N pre-release suffix, e.g. v0.1.0-alpha.16, v0.1.0-rc.1, \
             or v1.2.3."
        )
    };
    let trimmed = tag.trim();
    let bare = trimmed.strip_prefix('v').unwrap_or(trimmed);
    let (numbers, tier) = match bare.split_once('-') {
        Some((numbers, tier)) => (numbers, Some(tier)),
        None => (bare, None),
    };

    let fields: Vec<u64> = numbers
        .split('.')
        .map(number)
        .collect::<Option<_>>()
        .ok_or_else(malformed)?;
    let [major, minor, patch] = fields[..] else {
        return Err(malformed());
    };
    let (rank, suffix) = match tier {
        None => (999, String::new()),
        Some(tier) => {
            let (name, n) = tier.split_once('.').ok_or_else(malformed)?;
            let base = match name {
                "alpha" => 0,
                "beta" => 300,
                "rc" => 600,
                _ => return Err(malformed()),
            };
            let n = number(n).ok_or_else(malformed)?;
            within("Pre-release number", n, 299, tag)?;
            (base + n, format!("-{name}.{n}"))
        }
    };
    within("Major version", major, MAX_CODE / 10_000_000, tag)?;
    within("Minor version", minor, 99, tag)?;
    within("Patch version", patch, 99, tag)?;

    let code = major * 10_000_000 + minor * 100_000 + patch * 1_000 + rank;
    if code > MAX_CODE {
        return Err(format!(
            "The versionCode of tag \"{tag}\" would be {code}, above the {MAX_CODE} Android accepts."
        ));
    }
    Ok(Version {
        name: format!("{major}.{minor}.{patch}{suffix}"),
        code,
    })
}

fn number(digits: &str) -> Option<u64> {
    let plain = !digits.is_empty() && digits.bytes().all(|byte| byte.is_ascii_digit());
    plain.then(|| digits.parse().ok()).flatten()
}

fn within(what: &str, value: u64, max: u64, tag: &str) -> Result<(), String> {
    if value <= max {
        return Ok(());
    }
    Err(format!(
        "{what} {value} in tag \"{tag}\" exceeds the supported range (0..{max})."
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn code(tag: &str) -> u64 {
        from_tag(tag).expect(tag).code
    }

    #[test]
    fn a_tag_becomes_its_name_and_its_code() {
        for (tag, name, code) in [
            ("v0.1.0-alpha.16", "0.1.0-alpha.16", 100_016),
            ("v0.1.0-alpha.37", "0.1.0-alpha.37", 100_037),
            ("v0.1.0-beta.1", "0.1.0-beta.1", 100_301),
            ("v0.1.0-rc.1", "0.1.0-rc.1", 100_601),
            ("v0.1.0", "0.1.0", 100_999),
            ("v1.2.3", "1.2.3", 10_203_999),
            ("v2.0.0", "2.0.0", 20_000_999),
            // The `v` is optional, and spaces around the tag are not part of it.
            ("0.1.0-alpha.16", "0.1.0-alpha.16", 100_016),
            ("  v0.1.0  ", "0.1.0", 100_999),
        ] {
            let name = name.to_owned();
            assert_eq!(from_tag(tag), Ok(Version { name, code }), "{tag}");
        }
    }

    #[test]
    fn a_later_release_always_has_a_higher_code() {
        let path = [
            "v0.1.0-alpha.15",
            "v0.1.0-alpha.16",
            "v0.1.0-alpha.17",
            "v0.1.0-alpha.99",
            "v0.1.0-alpha.299",
            "v0.1.0-beta.1",
            "v0.1.0-beta.2",
            "v0.1.0-rc.1",
            "v0.1.0-rc.299",
            "v0.1.0",
            "v0.1.1-alpha.1",
            "v0.1.1",
            "v0.1.99",
            "v0.2.0-alpha.1",
            "v0.2.0",
            "v0.99.99",
            "v1.0.0-alpha.1",
            "v1.0.0",
            "v1.2.3",
        ];
        for pair in path.windows(2) {
            assert!(code(pair[0]) < code(pair[1]), "{pair:?}");
        }
        assert!(code("v1.2.3") <= MAX_CODE);
    }

    #[test]
    fn a_malformed_tag_is_refused() {
        for tag in [
            "",
            "v1.2",
            "v1.2.3.4",
            "vfoo",
            "vv1.2.3",
            "v1..3",
            "v+1.2.3",
            "v1.2.3-",
            "v1.2.3-alpha",
            "v1.2.3-alpha.",
            "v1.2.3-alpha.x",
            "v1.2.3-alpha.1.2",
            "v1.2.3-preview.1",
            "v1.2.3-dev.1",
            "v1.2.3-alpha.1+build",
        ] {
            let refused = from_tag(tag).expect_err(tag);
            assert!(refused.contains("Malformed release tag"), "{refused}");
        }
    }

    #[test]
    fn a_field_the_code_has_no_room_for_is_refused() {
        for (tag, field) in [
            ("v0.100.0", "Minor version 100"),
            ("v0.1.100", "Patch version 100"),
            ("v0.1.0-alpha.300", "Pre-release number 300"),
            ("v211.0.0", "Major version 211"),
            // Within its own bound, but over it once the rest is added.
            ("v210.0.0", "Android accepts"),
        ] {
            let refused = from_tag(tag).expect_err(tag);
            assert!(refused.contains(field), "{refused}");
        }
    }
}
