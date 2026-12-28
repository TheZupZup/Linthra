//! What it takes for a receiver to be believed. Every certificate and key is
//! made up (`testing.rs`).

use std::sync::LazyLock;

use super::certificate::Untrusted;
use super::device_auth::{self, Nonce, Refused, GOOGLE};
use super::revocation::{self, sha256, Revoked};
use super::testing::*;

static NONCE: LazyLock<Nonce> = LazyLock::new(|| device_auth::nonce().unwrap());

fn peer() -> Vec<u8> {
    connection().signed(&CONNECTION_KEY, &CONNECTION_KEY)
}

fn untrusted(why: Untrusted) -> Result<String, Refused> {
    Err(Refused::Certificate(why))
}

#[test]
fn a_genuine_device_is_known_by_its_key() {
    let peer = peer();
    let fingerprint: String = sha256(&DEVICE.spki())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let mut proof = Proof::new(&NONCE, &peer);
    assert_eq!(proof.verify(&NONCE, &peer, now()), Ok(fingerprint.clone()));

    // A renewed certificate for the same key is the same device.
    proof.device = Paper {
        serial: vec![9],
        ..device()
    }
    .signed(&DEVICE, &MAKER);
    assert_eq!(proof.verify(&NONCE, &peer, now()), Ok(fingerprint));
}

#[test]
fn a_proof_only_fits_the_connection_it_was_made_for() {
    // Somebody in the middle passes on a real device's answer: it covers the
    // device's connection to them, not theirs to us.
    let theirs = Paper {
        serial: vec![42],
        ..connection()
    }
    .signed(&CONNECTION_KEY, &CONNECTION_KEY);
    let proof = Proof::new(&NONCE, &theirs);
    assert_eq!(
        proof.verify(&NONCE, &peer(), now()),
        Err(Refused::WrongSignature)
    );
}

#[test]
fn a_proof_for_another_question_is_refused() {
    let peer = peer();
    let other = device_auth::nonce().unwrap();
    let proof = Proof::new(&other, &peer);
    assert_eq!(proof.verify(&NONCE, &peer, now()), Err(Refused::WrongNonce));

    // Nor does claiming our nonce over a signature made for another.
    let proof = Proof {
        nonce: NONCE.to_vec(),
        ..Proof::new(&other, &peer)
    };
    assert_eq!(
        proof.verify(&NONCE, &peer, now()),
        Err(Refused::WrongSignature)
    );
}

#[test]
fn a_receiver_from_before_nonces_is_accepted_on_its_connection_only() {
    let peer = peer();
    let old = Proof {
        nonce: Vec::new(),
        signature: DEVICE.sign(&peer),
        ..Proof::new(&NONCE, &peer)
    };
    assert!(old.verify(&NONCE, &peer, now()).is_ok());
    let another = Paper {
        serial: vec![42],
        ..connection()
    }
    .signed(&CONNECTION_KEY, &CONNECTION_KEY);
    assert_eq!(
        old.verify(&NONCE, &another, now()),
        Err(Refused::WrongSignature)
    );
}

#[test]
fn a_sha1_signature_is_accepted_from_old_devices() {
    use std::io::Write;
    use std::process::{Command, Stdio};
    let peer = peer();
    let file = std::env::temp_dir().join(format!("linthra-cast-key-{}", std::process::id()));
    std::fs::write(&file, &DEVICE.der).unwrap();
    let mut openssl = Command::new("openssl")
        .args(["dgst", "-sha1", "-keyform", "DER", "-sign"])
        .arg(&file)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    openssl.stdin.take().unwrap().write_all(&peer).unwrap();
    let signature = openssl.wait_with_output().unwrap().stdout;
    std::fs::remove_file(&file).unwrap();
    let mut proof = Proof {
        nonce: Vec::new(),
        digest: 0,
        signature,
        ..Proof::new(&NONCE, &peer)
    };
    assert!(proof.verify(&NONCE, &peer, now()).is_ok());
    proof.digest = 1;
    assert_eq!(
        proof.verify(&NONCE, &peer, now()),
        Err(Refused::WrongSignature)
    );
    proof.digest = 2;
    assert_eq!(proof.verify(&NONCE, &peer, now()), Err(Refused::NoProof));
}

#[test]
fn a_signature_changed_anywhere_is_refused() {
    let peer = peer();
    for at in [0, 100, 255] {
        let mut proof = Proof::new(&NONCE, &peer);
        proof.signature[at] ^= 1;
        assert_eq!(
            proof.verify(&NONCE, &peer, now()),
            Err(Refused::WrongSignature)
        );
    }
    let mut proof = Proof::new(&NONCE, &peer);
    proof.signature.insert(0, 0);
    assert_eq!(
        proof.verify(&NONCE, &peer, now()),
        Err(Refused::WrongSignature)
    );
}

#[test]
fn a_connection_certificate_out_of_its_dates_is_refused() {
    for (from, until) in [(1, 2), (-2, -1), (-1, 5), (-1, 3650)] {
        let peer = Paper {
            from: now() + from * DAY,
            until: now() + until * DAY,
            ..connection()
        }
        .signed(&CONNECTION_KEY, &CONNECTION_KEY);
        assert_eq!(
            Proof::new(&NONCE, &peer).verify(&NONCE, &peer, now()),
            Err(Refused::StaleConnection),
            "{from}..{until}"
        );
    }
}

#[test]
fn a_device_nobody_vouches_for_is_refused() {
    let peer = peer();
    let check = |device: Vec<u8>, intermediates: Vec<Vec<u8>>| {
        Proof {
            device,
            intermediates,
            ..Proof::new(&NONCE, &peer)
        }
        .verify(&NONCE, &peer, now())
    };
    let maker = issuer().signed(&MAKER, &ROOT);
    let good = device().signed(&DEVICE, &MAKER);
    assert!(check(good.clone(), vec![maker.clone()]).is_ok());

    // It signed its own certificate, or a stranger did.
    let unknown = untrusted(Untrusted::UnknownIssuer);
    assert_eq!(check(device().signed(&DEVICE, &DEVICE), vec![]), unknown);
    let stranger = issuer().signed(&STRANGER, &STRANGER);
    assert_eq!(
        check(device().signed(&DEVICE, &STRANGER), vec![stranger]),
        unknown
    );
    // The maker's certificate is missing.
    assert_eq!(check(good.clone(), vec![]), unknown);
    // Unneeded and unordered intermediates are no trouble.
    let extra = issuer().signed(&STRANGER, &STRANGER);
    assert!(check(good, vec![extra, maker]).is_ok());
}

#[test]
fn a_device_cannot_vouch_for_another() {
    // A genuine device's key signs a certificate for a made-up one.
    let peer = peer();
    let vouched_by = |paper: Paper| {
        Proof {
            device: device().signed(&OTHER_DEVICE, &DEVICE),
            intermediates: vec![
                paper.signed(&DEVICE, &MAKER),
                issuer().signed(&MAKER, &ROOT),
            ],
            ..Proof::by(&OTHER_DEVICE, &NONCE, &peer)
        }
        .verify(&NONCE, &peer, now())
    };
    assert!(matches!(vouched_by(device()), Err(Refused::Certificate(_))));
    // It is what the device's certificate allows that stops it, nothing else.
    assert!(vouched_by(issuer()).is_ok());
}

/// The verdict on a device whose own and whose maker's papers are these.
fn papers(own: &Paper, maker: &Paper, at: i64) -> Result<(), Untrusted> {
    // The connection has to be of that moment too.
    let peer = Paper {
        from: at - DAY,
        until: at + DAY,
        ..connection()
    }
    .signed(&CONNECTION_KEY, &CONNECTION_KEY);
    let proof = Proof {
        device: own.signed(&DEVICE, &MAKER),
        intermediates: vec![maker.signed(&MAKER, &ROOT)],
        ..Proof::new(&NONCE, &peer)
    };
    match proof.verify(&NONCE, &peer, at) {
        Ok(_) => Ok(()),
        Err(Refused::Certificate(why)) => Err(why),
        Err(_) => panic!("refused for something else than its certificates"),
    }
}

#[test]
fn certificates_only_do_what_they_are_for() {
    let not_allowed = Err(Untrusted::NotAllowed);
    let maker = issuer();
    let own = device();
    assert_eq!(papers(&own, &maker, now()), Ok(()));

    let with = |change: fn(&mut Paper)| {
        let mut paper = device();
        change(&mut paper);
        paper
    };
    // The device's own.
    for bad in [
        with(|p| p.ca = true),
        with(|p| p.usage = None),
        with(|p| p.usage = Some(0x04)),
        with(|p| p.unknown = Some(true)),
        // For servers only.
        with(|p| p.extended_usage = Some(vec![0x2b, 6, 1, 5, 5, 7, 3, 1])),
    ] {
        assert_eq!(papers(&bad, &maker, now()), not_allowed);
    }
    for fine in [
        with(|p| p.unknown = Some(false)),
        with(|p| p.extended_usage = Some(vec![0x2b, 6, 1, 5, 5, 7, 3, 2])),
    ] {
        assert_eq!(papers(&fine, &maker, now()), Ok(()));
    }

    // Its maker's.
    let with = |change: fn(&mut Paper)| {
        let mut paper = issuer();
        change(&mut paper);
        paper
    };
    for bad in [
        with(|p| p.ca = false),
        with(|p| p.usage = Some(0x80)),
        with(|p| p.unknown = Some(true)),
    ] {
        // No issuer it could come from, then.
        assert!(papers(&own, &bad, now()).is_err());
    }
    assert_eq!(
        papers(&own, &with(|p| p.path_length = Some(0)), now()),
        Ok(())
    );
}

#[test]
fn an_issuer_may_forbid_issuers_below_it() {
    let peer = peer();
    let check = |length| {
        let top = Paper {
            path_length: Some(length),
            ..issuer()
        };
        Proof {
            intermediates: vec![
                issuer().signed(&MAKER, &STRANGER),
                top.signed(&STRANGER, &ROOT),
            ],
            ..Proof::new(&NONCE, &peer)
        }
        .verify(&NONCE, &peer, now())
    };
    assert!(check(1).is_ok());
    assert!(matches!(check(0), Err(Refused::Certificate(_))));
}

#[test]
fn a_signature_of_another_kind_is_not_checked_as_this_one() {
    // ECDSA with SHA-256, whose OID nothing here verifies.
    let ecdsa = vec![0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2];
    let own = Paper {
        algorithm: ecdsa.clone(),
        ..device()
    };
    // Not RSA, so the NULL parameters are never looked at.
    assert_eq!(
        papers(&own, &issuer(), now()),
        Err(Untrusted::UnknownIssuer)
    );
    let mixed = Paper {
        outer_algorithm: Some(ecdsa),
        ..device()
    };
    assert_eq!(papers(&mixed, &issuer(), now()), Err(Untrusted::Malformed));
}

#[test]
fn long_lived_certificates_outlive_their_date() {
    let maker = issuer();
    let own = Paper {
        until: now() + 19 * 365 * DAY,
        ..device()
    };
    // The maker's runs out in nine years: ten years, so it gets more time.
    assert_eq!(papers(&own, &maker, now() + 10 * 365 * DAY), Ok(()));
    assert_eq!(papers(&own, &maker, now() + 33 * 365 * DAY), Ok(()));
    let late = now() + 35 * 365 * DAY;
    assert_eq!(papers(&own, &maker, late), Err(Untrusted::Expired));
    // Never before it began.
    let early = now() - 2 * 365 * DAY;
    assert_eq!(papers(&own, &maker, early), Err(Untrusted::Expired));

    // A certificate meant to be short is over when it is over.
    let short = Paper {
        until: now() + 2 * 365 * DAY,
        ..device()
    };
    assert_eq!(papers(&short, &maker, now()), Ok(()));
    let after = now() + 3 * 365 * DAY;
    assert_eq!(papers(&short, &maker, after), Err(Untrusted::Expired));
}

#[test]
fn a_device_that_was_taken_back_is_refused() {
    let peer = peer();
    let (from, until) = (now() - DAY, now() + DAY);
    let check = |list: Vec<u8>| {
        Proof {
            list,
            ..Proof::new(&NONCE, &peer)
        }
        .verify(&NONCE, &peer, now())
    };
    let list = |keys: &[&Key], serials| revocations(keys, serials, from, until, &LIST_SIGNER);
    assert!(check(list(&[&OTHER_DEVICE], Some((8, 20)))).is_ok());
    let revoked = Err(Refused::Revoked);
    assert_eq!(check(list(&[&DEVICE], None)), revoked);
    assert_eq!(check(list(&[&MAKER], None)), revoked);
    assert_eq!(check(list(&[&ROOT], None)), revoked);
    assert_eq!(check(list(&[], Some((7, 7)))), revoked);

    // A list that isn't Google's, isn't current or isn't a list counts for
    // nothing, as if the device had sent none.
    let forged = revocations(&[&DEVICE], None, from, until, &STRANGER);
    let old = revocations(&[&DEVICE], None, from - 9 * DAY, from, &LIST_SIGNER);
    for ignored in [forged, old, vec![1, 2, 3]] {
        assert!(check(ignored).is_ok());
    }
}

#[test]
fn an_answer_that_is_not_one_is_refused() {
    let peer = peer();
    let whole = Proof::new(&NONCE, &peer).message();
    let refused =
        |message: &[u8]| device_auth::verify(message, &NONCE, &peer, &roots(), now()).unwrap_err();
    assert_eq!(refused(&[]), Refused::NoProof);
    // An error instead of an answer.
    assert_eq!(refused(&[0x1a, 2, 8, 0]), Refused::NoProof);
    // Cut anywhere, it never passes and never panics.
    for end in (0..whole.len()).step_by(7) {
        refused(&whole[..end]);
    }
}

#[test]
fn damaged_certificates_never_pass() {
    let peer = peer();
    let good = Proof::new(&NONCE, &peer);
    let device = good.device.clone();
    for at in 0..device.len() {
        let mut damaged = device.clone();
        damaged[at] ^= 0x01;
        let proof = Proof {
            device: damaged,
            ..Proof {
                device: Vec::new(),
                intermediates: good.intermediates.clone(),
                nonce: good.nonce.clone(),
                digest: 1,
                list: Vec::new(),
                signature: good.signature.clone(),
            }
        };
        assert!(proof.verify(&NONCE, &peer, now()).is_err(), "byte {at}");
    }
}

#[test]
fn the_pinned_roots_are_google_s() {
    let digest =
        |bytes: &[u8]| -> String { sha256(bytes).iter().map(|b| format!("{b:02x}")).collect() };
    assert_eq!(
        GOOGLE.devices.iter().map(|r| digest(r)).collect::<Vec<_>>(),
        [
            "809af14700b3fe2611ad597eb1584d6354313b64ccdb3390f097fa3e5826d6ca",
            "caf6d1e37b532203e01a76bf07187bb731ccd38801565ab2211a2c0ab7f3bc46",
        ]
    );
    assert_eq!(
        digest(GOOGLE.revocation),
        "8b77c60291f9d62764613083f49750b1c5caac2d9efbe5a28edf301f9d84831d"
    );
}

#[test]
fn the_shipped_list_is_signed_by_google() {
    let read = |bytes: &[u8]| Revoked::read(bytes, GOOGLE.revocation, revocation::SHIPPED_AT);
    let list = read(revocation::SHIPPED).expect("Google's signature");
    assert_ne!(list, Revoked::default());
    let mut changed = revocation::SHIPPED.to_vec();
    changed[60] ^= 1;
    assert_eq!(read(&changed), None);
}
