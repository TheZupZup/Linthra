//! Which Cast certificates Google has taken back.
//!
//! The list is a small signed protobuf whose signer chains to a root of its
//! own. A receiver sends its current copy along with its proof. Linthra ships
//! one too ([SHIPPED], the copy Chromium bundles) and always checks it, so a
//! device cannot hide from it by sending none.

use ring::digest;

use super::certificate::{self, Certificate, Digest, Purpose};
use super::proto::{self, Malformed};

/// Chromium's bundled list, from August 2023. Its dates are not checked: a
/// certificate that was taken back stays taken back.
pub const SHIPPED: &[u8] = include_bytes!("roots/revoked.crl");

/// A moment [SHIPPED] and its signer were valid at (8 August 2023).
pub const SHIPPED_AT: i64 = 1_691_500_000;

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Revoked {
    /// SHA-256 of the keys taken back.
    keys: Vec<[u8; 32]>,
    /// Serial numbers taken back, by SHA-256 of the key that issued them.
    serials: Vec<([u8; 32], std::ops::RangeInclusive<u64>)>,
}

impl Revoked {
    /// Reads `bundle` when it is signed for by `root` and current at `now`.
    /// None otherwise.
    pub fn read(bundle: &[u8], root: &[u8], now: i64) -> Option<Self> {
        Self::parse(bundle, root, now).ok().flatten()
    }

    fn parse(bundle: &[u8], root: &[u8], now: i64) -> Result<Option<Self>, Malformed> {
        for field in proto::fields(bundle) {
            let (1, list) = field? else { continue };
            let (mut signed, mut signer, mut signature) = (&[][..], &[][..], &[][..]);
            for field in proto::fields(list.bytes()?) {
                match field? {
                    (1, value) => signed = value.bytes()?,
                    (2, value) => signer = value.bytes()?,
                    (3, value) => signature = value.bytes()?,
                    _ => {}
                }
            }
            let Some((revoked, dates)) = Self::parse_list(signed)? else {
                continue; // A version from the future: look for one we know.
            };
            let trusted = dates.contains(&now)
                && certificate::path(signer, &[], &[root], Purpose::List, now).is_ok_and(|path| {
                    path[0]
                        .key()
                        .is_some_and(|key| key.verifies(Digest::Sha256, signed, signature))
                });
            return Ok(trusted.then_some(revoked));
        }
        Ok(None)
    }

    #[allow(clippy::type_complexity)]
    fn parse_list(list: &[u8]) -> Result<Option<(Self, std::ops::RangeInclusive<i64>)>, Malformed> {
        let mut revoked = Revoked::default();
        let (mut version, mut from, mut until) = (0, 0, 0);
        for field in proto::fields(list) {
            match field? {
                (1, value) => version = value.varint()?,
                (2, value) => from = value.varint()?,
                (3, value) => until = value.varint()?,
                (4, value) => revoked.keys.push(hash_from(value.bytes()?)?),
                (5, value) => {
                    let (mut issuer, mut first, mut last) = (&[][..], 0, 0);
                    for field in proto::fields(value.bytes()?) {
                        match field? {
                            (1, value) => issuer = value.bytes()?,
                            (2, value) => first = value.varint()?,
                            (3, value) => last = value.varint()?,
                            _ => {}
                        }
                    }
                    if last < first {
                        return Err(Malformed);
                    }
                    revoked.serials.push((hash_from(issuer)?, first..=last));
                }
                _ => {}
            }
        }
        if version != 0 {
            return Ok(None);
        }
        let date = |seconds: u64| i64::try_from(seconds).map_err(|_| Malformed);
        Ok(Some((revoked, date(from)?..=date(until)?)))
    }

    /// Whether any certificate on `path` (leaf first, root last) was taken
    /// back.
    pub fn covers(&self, path: &[Certificate]) -> bool {
        let keys: Vec<[u8; 32]> = path.iter().map(|c| sha256(c.spki)).collect();
        let key_revoked = keys.iter().any(|key| self.keys.contains(key));
        let serial_revoked = path
            .iter()
            .zip(keys.iter().skip(1))
            .any(|(issued, issuer)| {
                issued.serial.is_some_and(|serial| {
                    self.serials
                        .iter()
                        .any(|(by, range)| by == issuer && range.contains(&serial))
                })
            });
        key_revoked || serial_revoked
    }
}

fn hash_from(bytes: &[u8]) -> Result<[u8; 32], Malformed> {
    bytes.try_into().map_err(|_| Malformed)
}

pub fn sha256(bytes: &[u8]) -> [u8; 32] {
    let digest = digest::digest(&digest::SHA256, bytes);
    digest.as_ref().try_into().expect("SHA-256 is 32 bytes")
}
