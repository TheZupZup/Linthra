//! A made-up Cast world for the tests: roots, intermediates and devices with
//! keys of their own, none of them real. The keys come from the `openssl`
//! command, once per test run; the certificates are written here, so a test
//! can get any detail of one wrong.

use std::process::Command;
use std::sync::LazyLock;

use ring::rand::SystemRandom;
use ring::signature::{self, KeyPair, RsaKeyPair};

use super::device_auth::{self, Nonce, Roots};
use super::proto::Writer;

pub struct Key {
    /// PKCS#1 or PKCS#8, whichever this openssl writes.
    pub der: Vec<u8>,
    pub pair: RsaKeyPair,
}

impl Key {
    fn new() -> Self {
        let made = Command::new("openssl")
            .args(["genpkey", "-algorithm", "RSA", "-outform", "DER"])
            .args(["-pkeyopt", "rsa_keygen_bits:2048"])
            .output()
            .expect("these tests need the openssl command");
        assert!(made.status.success());
        Key {
            pair: RsaKeyPair::from_der(&made.stdout)
                .or_else(|_| RsaKeyPair::from_pkcs8(&made.stdout))
                .unwrap(),
            der: made.stdout,
        }
    }

    pub fn sign(&self, message: &[u8]) -> Vec<u8> {
        let mut signature = vec![0; self.pair.public().modulus_len()];
        self.pair
            .sign(
                &signature::RSA_PKCS1_SHA256,
                &SystemRandom::new(),
                message,
                &mut signature,
            )
            .unwrap();
        signature
    }

    pub fn spki(&self) -> Vec<u8> {
        let algorithm = tlv(0x30, &[&oid(&RSA)[..], &[5, 0]].concat());
        tlv(
            0x30,
            &[algorithm, bits(self.pair.public_key().as_ref())].concat(),
        )
    }
}

macro_rules! keys {
    ($($name:ident),*) => {
        $(pub static $name: LazyLock<Key> = LazyLock::new(Key::new);)*
    };
}
keys!(
    ROOT,
    MAKER,
    DEVICE,
    OTHER_DEVICE,
    STRANGER,
    CONNECTION_KEY,
    LIST_ROOT,
    LIST_SIGNER
);

const RSA: [u8; 9] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 1];
pub const SHA256_RSA: [u8; 9] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 0x0b];
pub const DAY: i64 = 86_400;

pub fn tlv(tag: u8, content: &[u8]) -> Vec<u8> {
    let mut out = vec![tag];
    match content.len() {
        n if n < 0x80 => out.push(n as u8),
        n if n < 0x100 => out.extend([0x81, n as u8]),
        n => out.extend([0x82, (n >> 8) as u8, n as u8]),
    }
    out.extend_from_slice(content);
    out
}

fn oid(id: &[u8]) -> Vec<u8> {
    tlv(6, id)
}

fn bits(bytes: &[u8]) -> Vec<u8> {
    tlv(3, &[&[0], bytes].concat())
}

/// Seconds since 1970 as a GeneralizedTime.
fn time(at: i64) -> Vec<u8> {
    let (mut days, rest) = (at.div_euclid(DAY), at.rem_euclid(DAY));
    let mut year = 1970;
    let leap = |y: i64| y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
    while days >= 365 + i64::from(leap(year)) {
        days -= 365 + i64::from(leap(year));
        year += 1;
    }
    let mut month = 0;
    let lengths = [
        31,
        28 + i64::from(leap(year)),
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    while days >= lengths[month] {
        days -= lengths[month];
        month += 1;
    }
    let text = format!(
        "{year:04}{:02}{:02}{:02}{:02}{:02}Z",
        month + 1,
        days + 1,
        rest / 3600,
        rest / 60 % 60,
        rest % 60
    );
    tlv(0x18, text.as_bytes())
}

/// What a certificate says.
#[derive(Clone)]
pub struct Paper {
    pub serial: Vec<u8>,
    pub from: i64,
    pub until: i64,
    pub ca: bool,
    pub path_length: Option<u8>,
    /// The first byte of the key usage bits.
    pub usage: Option<u8>,
    pub extended_usage: Option<Vec<u8>>,
    /// The id of an extension nobody knows, and whether it is critical.
    pub unknown: Option<bool>,
    pub algorithm: Vec<u8>,
    /// The algorithm in the unsigned part, when it differs.
    pub outer_algorithm: Option<Vec<u8>>,
}

pub fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

/// A device's certificate: ten years, signs data.
pub fn device() -> Paper {
    Paper {
        serial: vec![7],
        from: now() - 365 * DAY,
        until: now() + 9 * 365 * DAY,
        ca: false,
        path_length: None,
        usage: Some(0x80),
        extended_usage: None,
        unknown: None,
        algorithm: SHA256_RSA.to_vec(),
        outer_algorithm: None,
    }
}

/// An issuer's certificate.
pub fn issuer() -> Paper {
    Paper {
        ca: true,
        usage: Some(0x04),
        ..device()
    }
}

/// The certificate a receiver makes for its own connection.
pub fn connection() -> Paper {
    Paper {
        from: now() - DAY,
        until: now() + DAY,
        ..device()
    }
}

impl Paper {
    /// Written out for `key` and signed by `by`.
    pub fn signed(&self, key: &Key, by: &Key) -> Vec<u8> {
        let extension = |id: &[u8], critical: bool, value: &[u8]| {
            let mut fields = oid(id);
            if critical {
                fields.extend([1, 1, 0xff]);
            }
            fields.extend(tlv(4, value));
            tlv(0x30, &fields)
        };
        let mut extensions = Vec::new();
        let mut constraints = Vec::new();
        if self.ca {
            constraints.extend([1, 1, 0xff]);
        }
        if let Some(length) = self.path_length {
            constraints.extend([2, 1, length]);
        }
        extensions.extend(extension(
            &[0x55, 0x1d, 0x13],
            true,
            &tlv(0x30, &constraints),
        ));
        if let Some(usage) = self.usage {
            extensions.extend(extension(&[0x55, 0x1d, 0x0f], true, &[3, 2, 0, usage]));
        }
        if let Some(usage) = &self.extended_usage {
            let usage = tlv(0x30, &oid(usage));
            extensions.extend(extension(&[0x55, 0x1d, 0x25], false, &usage));
        }
        if let Some(critical) = self.unknown {
            extensions.extend(extension(&[0x55, 0x1d, 0x1e], critical, &[0x30, 0]));
        }
        let algorithm = |id: &[u8]| tlv(0x30, &[&oid(id)[..], &[5, 0]].concat());
        let tbs = tlv(
            0x30,
            &[
                tlv(0xa0, &[2, 1, 2]),
                tlv(2, &self.serial),
                algorithm(&self.algorithm),
                tlv(0x30, &[]),
                tlv(0x30, &[time(self.from), time(self.until)].concat()),
                tlv(0x30, &[]),
                key.spki(),
                tlv(0xa3, &tlv(0x30, &extensions)),
            ]
            .concat(),
        );
        let outer = self.outer_algorithm.as_ref().unwrap_or(&self.algorithm);
        let signature = bits(&by.sign(&tbs));
        tlv(0x30, &[tbs, algorithm(outer), signature].concat())
    }
}

/// The roots of this world.
pub fn roots() -> Roots<'static> {
    static DEVICES: LazyLock<Vec<u8>> = LazyLock::new(|| issuer().signed(&ROOT, &ROOT));
    static LISTS: LazyLock<Vec<u8>> = LazyLock::new(|| issuer().signed(&LIST_ROOT, &LIST_ROOT));
    static ALL: LazyLock<[&'static [u8]; 1]> = LazyLock::new(|| [&DEVICES[..]]);
    Roots {
        devices: &ALL[..],
        revocation: &LISTS,
    }
}

pub fn static_roots() -> &'static Roots<'static> {
    static ROOTS: LazyLock<Roots<'static>> = LazyLock::new(roots);
    &ROOTS
}

/// A receiver's answer to a challenge, every part of which can be wrong.
pub struct Proof {
    pub device: Vec<u8>,
    pub intermediates: Vec<Vec<u8>>,
    pub nonce: Vec<u8>,
    /// 1 for SHA-256.
    pub digest: u64,
    pub list: Vec<u8>,
    pub signature: Vec<u8>,
}

impl Proof {
    /// What the device with [DEVICE]'s key answers on the connection `peer`.
    pub fn new(nonce: &Nonce, peer: &[u8]) -> Self {
        Self::by(&DEVICE, nonce, peer)
    }

    pub fn by(device_key: &Key, nonce: &Nonce, peer: &[u8]) -> Self {
        Proof {
            device: device().signed(device_key, &MAKER),
            intermediates: vec![issuer().signed(&MAKER, &ROOT)],
            nonce: nonce.to_vec(),
            digest: 1,
            list: Vec::new(),
            signature: device_key.sign(&[nonce, peer].concat()),
        }
    }

    pub fn message(&self) -> Vec<u8> {
        let mut response = Writer::default()
            .bytes(1, &self.signature)
            .bytes(2, &self.device);
        for intermediate in &self.intermediates {
            response = response.bytes(3, intermediate);
        }
        let response = response
            .varint(4, 1)
            .bytes(5, &self.nonce)
            .varint(6, self.digest)
            .bytes(7, &self.list)
            .done();
        Writer::default().bytes(2, &response).done()
    }

    pub fn verify(
        &self,
        nonce: &Nonce,
        peer: &[u8],
        at: i64,
    ) -> Result<String, device_auth::Refused> {
        device_auth::verify(&self.message(), nonce, peer, &roots(), at)
    }
}

/// A revocation list: which keys, and which serials of [MAKER]'s.
pub fn revocations(
    keys: &[&Key],
    serials: Option<(u64, u64)>,
    from: i64,
    until: i64,
    signer: &Key,
) -> Vec<u8> {
    let hash = |key: &Key| super::revocation::sha256(&key.spki());
    let mut list = Writer::default()
        .varint(1, 0)
        .varint(2, from as u64)
        .varint(3, until as u64);
    for key in keys {
        list = list.bytes(4, &hash(key));
    }
    if let Some((first, last)) = serials {
        let range = Writer::default()
            .bytes(1, &hash(&MAKER))
            .varint(2, first)
            .varint(3, last)
            .done();
        list = list.bytes(5, &range);
    }
    let list = list.done();
    let one = Writer::default()
        .bytes(1, &list)
        .bytes(2, &device().signed(&LIST_SIGNER, &LIST_ROOT))
        .bytes(3, &signer.sign(&list))
        .done();
    Writer::default().bytes(1, &one).done()
}
