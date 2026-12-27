//! Cast device certificates: proving that one was issued by one of the Cast
//! roots.
//!
//! The proving is webpki's, the X.509 implementation rustls uses: paths,
//! signatures, dates, constraints and critical extensions. It leaves three
//! things to its caller, and those are here: SHA-1, which devices from before
//! 2015 still need, the key usage, and the date a chain is checked at.

use ring::signature::{self, UnparsedPublicKey};
use rustls::pki_types::{
    AlgorithmIdentifier, CertificateDer, InvalidSignature, SignatureVerificationAlgorithm, UnixTime,
};
use webpki::{
    ring as algorithms, EndEntityCert, ExtendedKeyUsageValidator, KeyPurposeIdIter, KeyUsage,
    RequiredEkuNotFoundContext,
};

use super::der::{self, tag, Malformed, Reader};

const RSA_KEY: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];

const KEY_USAGE: &[u8] = &[0x55, 0x1d, 0x0f];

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
    /// have nothing better. What breaks SHA-1 (crafting two inputs that
    /// collide) needs a say in what gets signed, and here the device signs its
    /// own certificate.
    Sha1,
    Sha256,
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
        };
        UnparsedPublicKey::new(algorithm, self.0)
            .verify(message, signature)
            .is_ok()
    }
}

#[derive(Debug, Clone)]
pub struct Certificate<'a> {
    /// The serial number, when it fits 64 bits.
    pub serial: Option<u64>,
    pub not_before: i64,
    pub not_after: i64,
    /// The whole SubjectPublicKeyInfo: what revocation lists and pins hash.
    pub spki: &'a [u8],
    /// The key itself, of whatever kind.
    pub public_key: &'a [u8],
    key: Option<Key<'a>>,
    /// Without the extension an issuer is unrestricted; a device has to say it
    /// signs data.
    signs_data: bool,
    signs_certificates: bool,
}

impl<'a> Certificate<'a> {
    pub fn parse(bytes: &'a [u8]) -> der::Result<Self> {
        let mut outer = Reader::new(bytes);
        let mut certificate = outer.sequence()?;
        outer.end()?;
        let tbs = certificate.expect(tag::SEQUENCE)?;
        certificate.expect(tag::SEQUENCE)?; // Signature algorithm.
        certificate.whole_bits()?;
        certificate.end()?;

        let mut fields = Reader::new(tbs.content);
        if let Some(version) = fields.optional(0xa0)? {
            let mut version = Reader::new(version.content);
            version.unsigned()?;
            version.end()?;
        }
        let serial = der::unsigned(fields.expect(tag::INTEGER)?.content)?;
        fields.expect(tag::SEQUENCE)?; // Signature algorithm, again.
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
            serial,
            not_before,
            not_after,
            spki,
            public_key,
            key: is_rsa.then_some(Key(public_key)),
            signs_data: false,
            signs_certificates: true,
        };
        if let Some(extensions) = extensions {
            let mut wrapper = Reader::new(extensions.content);
            let mut list = wrapper.sequence()?;
            wrapper.end()?;
            while !list.is_empty() {
                parsed.extension(list.sequence()?)?;
            }
        }
        Ok(parsed)
    }

    fn extension(&mut self, mut extension: Reader<'a>) -> der::Result<()> {
        let id = extension.expect(tag::OID)?.content;
        extension.optional(tag::BOOLEAN)?; // Critical.
        let mut value = Reader::new(extension.expect(tag::OCTET_STRING)?.content);
        extension.end()?;
        if id == KEY_USAGE {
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
        Ok(())
    }

    /// The certificate's key, when it is an RSA one.
    pub fn key(&self) -> Option<Key<'a>> {
        self.key
    }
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

/// SHA-1 with RSA, which webpki doesn't offer.
#[derive(Debug)]
struct Sha1Rsa;

impl SignatureVerificationAlgorithm for Sha1Rsa {
    fn verify_signature(
        &self,
        public_key: &[u8],
        message: &[u8],
        signature: &[u8],
    ) -> Result<(), InvalidSignature> {
        Key(public_key)
            .verifies(Digest::Sha1, message, signature)
            .then_some(())
            .ok_or(InvalidSignature)
    }

    fn public_key_alg_id(&self) -> AlgorithmIdentifier {
        rustls::pki_types::alg_id::RSA_ENCRYPTION
    }

    fn signature_alg_id(&self) -> AlgorithmIdentifier {
        // sha1WithRSAEncryption, with its NULL.
        AlgorithmIdentifier::from_slice(&[
            0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x05, 0x05, 0x00,
        ])
    }
}

/// What Cast certificates are signed with, by keys of at least 2048 bits.
static ALGORITHMS: &[&dyn SignatureVerificationAlgorithm] = &[
    algorithms::RSA_PKCS1_2048_8192_SHA256,
    algorithms::RSA_PKCS1_2048_8192_SHA384,
    algorithms::RSA_PKCS1_2048_8192_SHA512,
    &Sha1Rsa,
];

/// What a path is for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Purpose {
    /// A device proving itself: TLS client authentication, in X.509's terms.
    Device,
    /// Signing a revocation list. Nothing in those certificates says so.
    List,
}

impl ExtendedKeyUsageValidator for Purpose {
    fn validate(&self, usages: KeyPurposeIdIter<'_, '_>) -> Result<(), webpki::Error> {
        const CLIENT_AUTH: [usize; 9] = [1, 3, 6, 1, 5, 5, 7, 3, 2];
        const ANY: [usize; 5] = [2, 5, 29, 37, 0];
        let mut present = Vec::new();
        for usage in usages {
            let usage = usage?.to_decoded_oid();
            if *self == Purpose::List || usage == CLIENT_AUTH || usage == ANY {
                return Ok(());
            }
            present.push(usage);
        }
        if present.is_empty() {
            return Ok(()); // Not limited to anything.
        }
        let required = KeyUsage::client_auth();
        Err(webpki::Error::RequiredEkuNotFoundContext(
            RequiredEkuNotFoundContext { required, present },
        ))
    }
}

impl From<webpki::Error> for Untrusted {
    fn from(error: webpki::Error) -> Self {
        use webpki::Error as E;
        match error {
            E::CertExpired { .. } | E::CertNotValidYet { .. } => Untrusted::Expired,
            E::UnknownIssuer
            | E::InvalidSignatureForPublicKey
            | E::UnsupportedSignatureAlgorithmContext(_)
            | E::UnsupportedSignatureAlgorithmForPublicKeyContext(_) => Untrusted::UnknownIssuer,
            E::CaUsedAsEndEntity
            | E::EndEntityUsedAsCa
            | E::PathLenConstraintViolated
            | E::NameConstraintViolation
            | E::RequiredEkuNotFoundContext(_)
            | E::UnsupportedCriticalExtension => Untrusted::NotAllowed,
            _ => Untrusted::Malformed,
        }
    }
}

/// The path from `leaf` to one of `roots`, leaf first and root last, valid at
/// `now` for `purpose`. A root's own dates are not checked: it is trusted
/// because it is pinned here, and stops being trusted when it is taken out.
pub fn path<'a>(
    leaf: &'a [u8],
    intermediates: &'a [Vec<u8>],
    roots: &'a [&'a [u8]],
    purpose: Purpose,
    now: i64,
) -> Result<Vec<Certificate<'a>>, Untrusted> {
    if intermediates.len() > MAX_INTERMEDIATES {
        return Err(Untrusted::Malformed);
    }
    let own = Certificate::parse(leaf)?;
    let issuers = intermediates
        .iter()
        .map(|bytes| Certificate::parse(bytes))
        .collect::<der::Result<Vec<_>>>()?;
    let at = u64::try_from(checked_date(&own, &issuers, now)).map_err(|_| Untrusted::Expired)?;

    let leaf = CertificateDer::from(leaf);
    let sent: Vec<_> = intermediates
        .iter()
        .map(|bytes| CertificateDer::from(&bytes[..]))
        .collect();
    let pinned: Vec<_> = roots.iter().map(|&r| CertificateDer::from(r)).collect();
    let anchors = pinned
        .iter()
        .map(webpki::anchor_from_trusted_cert)
        .collect::<Result<Vec<_>, _>>()?;
    let certificate = EndEntityCert::try_from(&leaf)?;
    // Also turns down a path webpki would take, so that it looks for another.
    let issuers_may_issue = |path: &webpki::VerifiedPath| {
        path.intermediate_certificates()
            .all(|issuer| {
                Certificate::parse(&issuer.der()).is_ok_and(|issuer| issuer.signs_certificates)
            })
            .then_some(())
            .ok_or(webpki::Error::EndEntityUsedAsCa)
    };
    let verified = certificate.verify_for_usage(
        ALGORITHMS,
        &anchors,
        &sent,
        UnixTime::since_unix_epoch(std::time::Duration::from_secs(at)),
        purpose,
        None,
        Some(&issuers_may_issue),
    )?;

    let mut path = vec![own];
    for issuer in verified.intermediate_certificates() {
        let der = issuer.der();
        let place = sent.iter().position(|bytes| *bytes == der);
        path.push(issuers[place.ok_or(Untrusted::Malformed)?].clone());
    }
    let anchor = anchors
        .iter()
        .position(|anchor| std::ptr::eq(anchor, verified.anchor()))
        .ok_or(Untrusted::Malformed)?;
    path.push(Certificate::parse(roots[anchor])?);
    Ok(path)
}

/// The date a device chain is checked at, which is `now` except for a
/// long-lived chain that has run out.
///
/// Google's own senders give those fifteen more years. Cast hardware outlives
/// its certificates (the intermediate of the 2015 Chromecasts ran out in March
/// 2025 and took every one of them down for days), and an expired ten-year
/// certificate says nothing about the device. Same rule as Chromium's
/// `GetValidationDate`.
fn checked_date(leaf: &Certificate, issuers: &[Certificate], now: i64) -> i64 {
    let sent = || std::iter::once(leaf).chain(issuers);
    let ends = sent().map(|c| c.not_after).min().unwrap_or(now);
    let long_lived = sent().all(|c| c.not_after.saturating_sub(c.not_before) > 5 * 365 * DAY);
    let latest = leaf.not_after.saturating_add(15 * 365 * DAY);
    if long_lived && (ends..=latest).contains(&now) {
        ends - 7 * DAY
    } else {
        now
    }
}

/// Whether `leaf` says it may sign data, which is what a device does to prove
/// itself.
pub fn may_speak_for_a_device(leaf: &Certificate) -> bool {
    leaf.signs_data
}
