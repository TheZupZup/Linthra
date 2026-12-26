//! Cast device certificates: reading one, and proving that it was issued by
//! one of the Cast roots.
//!
//! This is not general X.509. A device certificate chains to a pinned root
//! through at most a few intermediates, everything is RSA, and nothing is
//! fetched. Whatever falls outside that is refused rather than interpreted.

use ring::signature::{self, UnparsedPublicKey};

use super::der::{self, tag, Malformed, Reader};

const SHA1_RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x05];
const SHA256_RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b];
const SHA384_RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0c];
const SHA512_RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0d];
const RSA_KEY: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];

const SUBJECT_KEY_ID: &[u8] = &[0x55, 0x1d, 0x0e];
const KEY_USAGE: &[u8] = &[0x55, 0x1d, 0x0f];
const BASIC_CONSTRAINTS: &[u8] = &[0x55, 0x1d, 0x13];
const CERTIFICATE_POLICIES: &[u8] = &[0x55, 0x1d, 0x20];
const AUTHORITY_KEY_ID: &[u8] = &[0x55, 0x1d, 0x23];
const EXTENDED_KEY_USAGE: &[u8] = &[0x55, 0x1d, 0x25];

const CLIENT_AUTH: &[u8] = &[0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x02];
const ANY_USAGE: &[u8] = &[0x55, 0x1d, 0x25, 0x00];

const DAY: i64 = 24 * 60 * 60;

/// How many intermediates a receiver may send. Real chains have one or two.
const MAX_INTERMEDIATES: usize = 5;

/// Why a chain is not trusted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Untrusted {
    /// Not a certificate this profile reads.
    Malformed,
    /// No path to a Cast root.
    UnknownIssuer,
    /// Not valid at this time.
    Expired,
    /// A certificate used for something it isn't allowed to do.
    NotAllowed,
}

impl From<Malformed> for Untrusted {
    fn from(_: Malformed) -> Self {
        Untrusted::Malformed
    }
}

/// The digest an RSA PKCS#1 v1.5 signature is made with.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Digest {
    /// Still accepted, as every Cast sender does: devices from before 2015
    /// have nothing better, in their chain or their signature. What breaks
    /// SHA-1 (crafting two inputs that collide) needs a say in what gets
    /// signed, and here the device signs its own certificate.
    Sha1,
    Sha256,
    Sha384,
    Sha512,
}

/// An RSA public key, as its `RSAPublicKey` DER.
#[derive(Debug, Clone, Copy)]
pub struct Key<'a>(&'a [u8]);

impl Key<'_> {
    /// Whether `signature` over `message` was made by this key. Keys under
    /// 2048 bits never verify anything.
    pub fn verifies(&self, digest: Digest, message: &[u8], signature: &[u8]) -> bool {
        let algorithm: &'static dyn signature::VerificationAlgorithm = match digest {
            Digest::Sha1 => &signature::RSA_PKCS1_2048_8192_SHA1_FOR_LEGACY_USE_ONLY,
            Digest::Sha256 => &signature::RSA_PKCS1_2048_8192_SHA256,
            Digest::Sha384 => &signature::RSA_PKCS1_2048_8192_SHA384,
            Digest::Sha512 => &signature::RSA_PKCS1_2048_8192_SHA512,
        };
        UnparsedPublicKey::new(algorithm, self.0)
            .verify(message, signature)
            .is_ok()
    }
}

#[derive(Debug, Clone)]
pub struct Certificate<'a> {
    signed: &'a [u8],
    digest: Option<Digest>,
    signature: &'a [u8],
    /// The serial number, when it fits 64 bits.
    pub serial: Option<u64>,
    pub not_before: i64,
    pub not_after: i64,
    /// The whole SubjectPublicKeyInfo: what revocation lists and pins hash.
    pub spki: &'a [u8],
    /// The key itself, of whatever kind.
    pub public_key: &'a [u8],
    key: Option<Key<'a>>,
    ca: bool,
    path_length: Option<u64>,
    signs_data: bool,
    signs_certificates: bool,
    client_auth: bool,
    /// A critical extension nothing here implements.
    unknown_critical: bool,
}

impl<'a> Certificate<'a> {
    pub fn parse(bytes: &'a [u8]) -> der::Result<Self> {
        let mut outer = Reader::new(bytes);
        let mut certificate = outer.sequence()?;
        outer.end()?;
        let tbs = certificate.expect(tag::SEQUENCE)?;
        let algorithm = certificate.expect(tag::SEQUENCE)?;
        let signature = certificate.whole_bits()?;
        certificate.end()?;

        let mut fields = Reader::new(tbs.content);
        if let Some(version) = fields.optional(0xa0)? {
            let mut version = Reader::new(version.content);
            version.unsigned()?;
            version.end()?;
        }
        let serial = der::unsigned(fields.expect(tag::INTEGER)?.content)?;
        // Signed and unsigned copies of the algorithm have to agree, or the
        // check and the claim are about different things.
        if fields.expect(tag::SEQUENCE)?.raw != algorithm.raw {
            return Err(Malformed);
        }
        fields.expect(tag::SEQUENCE)?; // Issuer.
        let mut validity = fields.sequence()?;
        let not_before = der::time(&validity.any()?)?;
        let not_after = der::time(&validity.any()?)?;
        validity.end()?;
        fields.expect(tag::SEQUENCE)?; // Subject.
        let spki = fields.expect(tag::SEQUENCE)?.raw;
        fields.optional(0x81)?;
        fields.optional(0x82)?;
        let extensions = fields.optional(0xa3)?;
        fields.end()?;

        let (public_key, is_rsa) = key_of(spki)?;
        let mut parsed = Certificate {
            signed: tbs.raw,
            digest: digest_of(algorithm.content)?,
            signature,
            serial,
            not_before,
            not_after,
            spki,
            public_key,
            key: is_rsa.then_some(Key(public_key)),
            ca: false,
            path_length: None,
            // Without the extension an issuer is unrestricted; a device has to
            // say it signs data.
            signs_data: false,
            signs_certificates: true,
            client_auth: true,
            unknown_critical: false,
        };
        if let Some(extensions) = extensions {
            let mut wrapper = Reader::new(extensions.content);
            let mut list = wrapper.sequence()?;
            wrapper.end()?;
            let mut seen: Vec<&[u8]> = Vec::new();
            while !list.is_empty() {
                let id = parsed.extension(list.sequence()?)?;
                if seen.contains(&id) {
                    return Err(Malformed);
                }
                seen.push(id);
            }
        }
        Ok(parsed)
    }

    /// Reads one extension and answers which it was.
    fn extension(&mut self, mut extension: Reader<'a>) -> der::Result<&'a [u8]> {
        let id = extension.expect(tag::OID)?.content;
        let critical = match extension.optional(tag::BOOLEAN)? {
            Some(flag) => Reader::new(flag.raw).boolean()?,
            None => false,
        };
        let mut value = Reader::new(extension.expect(tag::OCTET_STRING)?.content);
        extension.end()?;
        match id {
            BASIC_CONSTRAINTS => {
                let mut fields = value.sequence()?;
                if let Some(ca) = fields.optional(tag::BOOLEAN)? {
                    self.ca = Reader::new(ca.raw).boolean()?;
                }
                if let Some(length) = fields.optional(tag::INTEGER)? {
                    self.path_length = Some(der::unsigned(length.content)?.ok_or(Malformed)?);
                }
                fields.end()?;
                value.end()?;
            }
            KEY_USAGE => {
                // The first content byte counts the unused bits.
                let [unused, bits @ ..] = value.expect(tag::BIT_STRING)?.content else {
                    return Err(Malformed);
                };
                if *unused > 7 || bits.is_empty() {
                    return Err(Malformed);
                }
                self.signs_data = bits[0] & 0x80 != 0;
                self.signs_certificates = bits[0] & 0x04 != 0;
                value.end()?;
            }
            EXTENDED_KEY_USAGE => {
                let mut usages = value.sequence()?;
                self.client_auth = false;
                while !usages.is_empty() {
                    let usage = usages.expect(tag::OID)?.content;
                    self.client_auth |= usage == CLIENT_AUTH || usage == ANY_USAGE;
                }
                value.end()?;
            }
            // Read by nobody here: the policy only marks audio devices, and
            // the key ids are hints for finding an issuer.
            CERTIFICATE_POLICIES | SUBJECT_KEY_ID | AUTHORITY_KEY_ID => {}
            _ => self.unknown_critical |= critical,
        }
        Ok(id)
    }

    /// The certificate's key, when it is an RSA one.
    pub fn key(&self) -> Option<Key<'a>> {
        self.key
    }

    /// Whether `issuer`'s key signed this certificate.
    fn is_signed_by(&self, issuer: &Certificate) -> bool {
        match (self.digest, issuer.key) {
            (Some(digest), Some(key)) => key.verifies(digest, self.signed, self.signature),
            _ => false,
        }
    }
}

/// The digest of a signature algorithm, None for one that isn't RSA PKCS#1.
fn digest_of(algorithm: &[u8]) -> der::Result<Option<Digest>> {
    let mut fields = Reader::new(algorithm);
    let digest = match fields.expect(tag::OID)?.content {
        SHA1_RSA => Digest::Sha1,
        SHA256_RSA => Digest::Sha256,
        SHA384_RSA => Digest::Sha384,
        SHA512_RSA => Digest::Sha512,
        _ => return Ok(None),
    };
    null_or_nothing(fields)?;
    Ok(Some(digest))
}

/// The key in a SubjectPublicKeyInfo, and whether it is an RSA one.
fn key_of(spki: &[u8]) -> der::Result<(&[u8], bool)> {
    let mut fields = Reader::new(spki).sequence()?;
    let mut algorithm = fields.sequence()?;
    let is_rsa = algorithm.expect(tag::OID)?.content == RSA_KEY;
    let key = fields.whole_bits()?;
    fields.end()?;
    if is_rsa {
        null_or_nothing(algorithm)?;
    }
    Ok((key, is_rsa))
}

fn null_or_nothing(mut parameters: Reader) -> der::Result<()> {
    if let Some(null) = parameters.optional(tag::NULL)? {
        if !null.content.is_empty() {
            return Err(Malformed);
        }
    }
    parameters.end()
}

/// The path from `leaf` to one of `roots`, leaf first and root last, with
/// every signature, date and constraint on it checked at `now`.
///
/// Issuers are found by whose key made the signature, not by name: the key is
/// what has to be right, and devices send intermediates in any order.
pub fn path<'a>(
    leaf: &'a [u8],
    intermediates: &'a [Vec<u8>],
    roots: &'a [&'a [u8]],
    now: i64,
) -> Result<Vec<Certificate<'a>>, Untrusted> {
    if intermediates.len() > MAX_INTERMEDIATES {
        return Err(Untrusted::Malformed);
    }
    let roots = roots
        .iter()
        .map(|root| Certificate::parse(root))
        .collect::<der::Result<Vec<_>>>()?;
    let mut unused = intermediates
        .iter()
        .map(|bytes| Certificate::parse(bytes))
        .collect::<der::Result<Vec<_>>>()?;

    let mut path = vec![Certificate::parse(leaf)?];
    let root = loop {
        let last = &path[path.len() - 1];
        if let Some(root) = roots.iter().find(|root| last.is_signed_by(root)) {
            break root.clone();
        }
        let next = unused
            .iter()
            .position(|issuer| last.is_signed_by(issuer))
            .ok_or(Untrusted::UnknownIssuer)?;
        path.push(unused.swap_remove(next));
    };

    let at = checked_date(&path, now);
    for (depth, certificate) in path.iter().enumerate() {
        if at < certificate.not_before || at > certificate.not_after {
            return Err(Untrusted::Expired);
        }
        if certificate.unknown_critical {
            return Err(Untrusted::NotAllowed);
        }
        if depth > 0 {
            may_issue(certificate, depth)?;
        }
    }
    // A root's own dates are not checked: it is trusted because it is pinned
    // here, and stops being trusted when it is taken out.
    may_issue(&root, path.len())?;
    path.push(root);
    Ok(path)
}

/// Whether a certificate `depth` steps above the leaf may be there.
fn may_issue(issuer: &Certificate, depth: usize) -> Result<(), Untrusted> {
    let between = depth as u64 - 1;
    let allowed = issuer.ca
        && issuer.signs_certificates
        && issuer.path_length.is_none_or(|most| between <= most);
    allowed.then_some(()).ok_or(Untrusted::NotAllowed)
}

/// The date a device chain is checked at, which is `now` except for a
/// long-lived chain that has run out.
///
/// Google's own senders give those fifteen more years. Cast hardware outlives
/// its certificates (the intermediate of the 2015 Chromecasts ran out in March
/// 2025 and took every one of them down for days), and an expired ten-year
/// certificate says nothing about the device. Same rule as Chromium's
/// `GetValidationDate`.
fn checked_date(path: &[Certificate], now: i64) -> i64 {
    let ends = path.iter().map(|c| c.not_after).min().unwrap_or(now);
    let long_lived = path
        .iter()
        .all(|c| c.not_after.saturating_sub(c.not_before) > 5 * 365 * DAY);
    let latest = path[0].not_after.saturating_add(15 * 365 * DAY);
    if long_lived && (ends..=latest).contains(&now) {
        ends - 7 * DAY
    } else {
        now
    }
}

/// Whether `leaf` may speak for a device: it signs data, isn't a CA, and is
/// meant to authenticate a peer.
pub fn may_speak_for_a_device(leaf: &Certificate) -> bool {
    leaf.signs_data && !leaf.ca && leaf.client_auth
}
