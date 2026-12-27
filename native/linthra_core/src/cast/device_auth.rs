//! Proof that the other end of a connection is a genuine Cast device.
//!
//! Anything on the network can answer to a speaker's name, and a receiver's
//! TLS certificate is one it made itself. So the sender asks it to sign that
//! certificate with the key its manufacturer put in it. The signature only
//! fits the connection it was asked on, and the key only counts if one of
//! Google's Cast roots stands behind it.

use ring::rand::{SecureRandom, SystemRandom};

use super::certificate::{self, Certificate, Digest, Purpose, Untrusted};
use super::proto::{self, Malformed, Writer};
use super::revocation::{self, Revoked};

pub const NAMESPACE: &str = "urn:x-cast:com.google.cast.tp.deviceauth";

/// How long a receiver's own TLS certificate may still have to run. They live
/// two days; one good for years is somebody's recording.
const MAX_REMAINING: i64 = 4 * 24 * 60 * 60;

/// The certificates everything is checked against.
pub struct Roots<'a> {
    pub devices: &'a [&'a [u8]],
    pub revocation: &'a [u8],
}

/// Google's own, as pinned by every Cast sender. The digests are recorded in
/// docs/design/cast-agent.md and checked by a test.
pub const GOOGLE: Roots<'static> = Roots {
    devices: &[
        include_bytes!("roots/cast_root_ca.crt"),
        include_bytes!("roots/eureka_root_ca.crt"),
    ],
    revocation: include_bytes!("roots/cast_crl_root_ca.crt"),
};

/// Why a receiver isn't trusted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refused {
    /// The answer couldn't be read, or was an error instead of an answer.
    NoProof,
    /// The connection's own certificate is out of its dates.
    StaleConnection,
    /// The answer is for somebody else's question.
    WrongNonce,
    Certificate(Untrusted),
    /// Google took this device's certificate back.
    Revoked,
    /// The signature doesn't fit this device and this connection.
    WrongSignature,
}

impl From<Malformed> for Refused {
    fn from(_: Malformed) -> Self {
        Refused::NoProof
    }
}

pub type Nonce = [u8; 16];

/// A nonce no one can guess, or None when the system has no randomness.
pub fn nonce() -> Option<Nonce> {
    let mut nonce = Nonce::default();
    SystemRandom::new().fill(&mut nonce).ok()?;
    Some(nonce)
}

/// The question: sign this connection's certificate, with SHA-256.
pub fn challenge(nonce: &Nonce) -> Vec<u8> {
    let challenge = Writer::default().bytes(2, nonce).varint(3, 1).done();
    Writer::default().bytes(1, &challenge).done()
}

struct Answer<'a> {
    signature: &'a [u8],
    device: &'a [u8],
    intermediates: Vec<Vec<u8>>,
    nonce: &'a [u8],
    digest: Digest,
    revocations: &'a [u8],
}

fn read_answer(message: &[u8]) -> Result<Answer<'_>, Refused> {
    let mut response = None;
    for field in proto::fields(message) {
        match field? {
            (2, value) => response = Some(value.bytes()?),
            (3, _) => return Err(Refused::NoProof),
            _ => {}
        }
    }
    let mut answer = Answer {
        signature: &[],
        device: &[],
        intermediates: Vec::new(),
        nonce: &[],
        digest: Digest::Sha1,
        revocations: &[],
    };
    for field in proto::fields(response.ok_or(Refused::NoProof)?) {
        match field? {
            (1, value) => answer.signature = value.bytes()?,
            (2, value) => answer.device = value.bytes()?,
            (3, value) => answer.intermediates.push(value.bytes()?.to_vec()),
            // 1 is RSA PKCS#1 v1.5, the only one anyone sends.
            (4, value) if value.varint()? != 1 => return Err(Refused::NoProof),
            (5, value) => answer.nonce = value.bytes()?,
            (6, value) => {
                answer.digest = match value.varint()? {
                    0 => Digest::Sha1,
                    1 => Digest::Sha256,
                    _ => return Err(Refused::NoProof),
                }
            }
            (7, value) => answer.revocations = value.bytes()?,
            _ => {}
        }
    }
    if answer.signature.is_empty() || answer.device.is_empty() {
        return Err(Refused::NoProof);
    }
    Ok(answer)
}

/// Checks `message`, the receiver's answer to [challenge], on a connection
/// whose TLS certificate is `peer`. Answers the device's fingerprint: SHA-256
/// of its public key, in hex.
pub fn verify(
    message: &[u8],
    nonce: &Nonce,
    peer: &[u8],
    roots: &Roots,
    now: i64,
) -> Result<String, Refused> {
    let connection = Certificate::parse(peer).map_err(|_| Refused::StaleConnection)?;
    if now < connection.not_before
        || now > connection.not_after
        || connection.not_after - now > MAX_REMAINING
    {
        return Err(Refused::StaleConnection);
    }

    let answer = read_answer(message)?;
    // Receivers older than the nonce send none. That is accepted, as in
    // Chromium: what stops a replay is that the signature covers this
    // connection's certificate, whose key the peer just used. A nonce that is
    // there has to be ours.
    if !answer.nonce.is_empty() && answer.nonce != nonce {
        return Err(Refused::WrongNonce);
    }

    let path = certificate::path(
        answer.device,
        &answer.intermediates,
        roots.devices,
        Purpose::Device,
        now,
    )
    .map_err(Refused::Certificate)?;
    let device = &path[0];
    if !certificate::may_speak_for_a_device(device) {
        return Err(Refused::Certificate(Untrusted::NotAllowed));
    }

    let signed = [answer.nonce, peer].concat();
    let key = device
        .key()
        .ok_or(Refused::Certificate(Untrusted::NotAllowed))?;
    if !key.verifies(answer.digest, &signed, answer.signature) {
        return Err(Refused::WrongSignature);
    }

    // The device's own list can be missing or out of date without that being
    // a refusal: a device with something to hide would simply send none.
    let sent = Revoked::read(answer.revocations, roots.revocation, now);
    let shipped = Revoked::read(
        revocation::SHIPPED,
        GOOGLE.revocation,
        revocation::SHIPPED_AT,
    );
    if [sent, shipped].iter().flatten().any(|r| r.covers(&path)) {
        return Err(Refused::Revoked);
    }

    Ok(revocation::sha256(device.spki)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect())
}
