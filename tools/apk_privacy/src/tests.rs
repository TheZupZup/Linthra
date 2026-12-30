use crate::apk::Apk;
use crate::surface::{baseline, surface};
use crate::xml::{self, Element, RESOURCE};
use crate::{matches, report, strings};
use std::collections::{BTreeMap, BTreeSet};

const MANIFEST: &str = r#"<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="org.example.app" android:versionName="1.2" android:versionCode="12">
  <uses-permission android:name="android.permission.INTERNET" />
  <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />
  <application android:allowBackup="false" android:networkSecurityConfig="@xml/network">
    <activity android:name=".Main" android:exported="true" />
    <service android:name="org.lib.Player" android:exported="false" />
    <receiver android:name="org.lib.Buttons">
      <intent-filter>
        <action android:name="android.intent.action.MEDIA_BUTTON" />
      </intent-filter>
    </receiver>
  </application>
</manifest>"#;

fn lines(text: &str) -> BTreeSet<String> {
    surface(&xml::from_text(text).unwrap())
}

/// The binary form of `root`, the way aapt2 writes it.
fn binary(root: &Element, utf8: bool) -> Vec<u8> {
    fn collect(element: &Element, strings: &mut Vec<String>) {
        strings.push(element.name.clone());
        for (key, value) in &element.attributes {
            strings.extend([key.clone(), value.clone()]);
        }
        element
            .children
            .iter()
            .for_each(|child| collect(child, strings));
    }
    fn chunk(kind: u16, header: u16, body: &[u8]) -> Vec<u8> {
        let mut out = [kind.to_le_bytes(), header.to_le_bytes()].concat();
        out.extend((body.len() as u32 + 8).to_le_bytes());
        out.extend(body);
        out
    }
    fn write(element: &Element, strings: &[String], out: &mut Vec<u8>) {
        let index = |text: &str| strings.iter().position(|s| s == text).unwrap() as u32;
        let words = |words: &[u32]| {
            words
                .iter()
                .flat_map(|w| w.to_le_bytes())
                .collect::<Vec<_>>()
        };
        let mut body = words(&[1, u32::MAX, u32::MAX, index(&element.name)]);
        for half in [20u16, 20, element.attributes.len() as u16, 0, 0, 0] {
            body.extend(half.to_le_bytes());
        }
        for (key, value) in &element.attributes {
            let (kind, data) = match value.as_str() {
                RESOURCE => (0x01u32, 0x7f01_0000),
                "true" => (0x12, u32::MAX),
                "false" => (0x12, 0),
                number if number.parse::<u32>().is_ok() => (0x10, number.parse().unwrap()),
                text => (0x03, index(text)),
            };
            body.extend(words(&[
                u32::MAX,
                index(key),
                u32::MAX,
                kind << 24 | 8,
                data,
            ]));
        }
        out.extend(chunk(0x0102, 16, &body));
        element
            .children
            .iter()
            .for_each(|child| write(child, strings, out));
        out.extend(chunk(
            0x0103,
            16,
            &words(&[1, u32::MAX, u32::MAX, index(&element.name)]),
        ));
    }

    let mut strings = Vec::new();
    collect(root, &mut strings);
    let (mut offsets, mut data) = (Vec::new(), Vec::new());
    for text in &strings {
        offsets.extend((data.len() as u32).to_le_bytes());
        if utf8 {
            data.extend([text.len() as u8, text.len() as u8]);
            data.extend(text.bytes());
            data.push(0);
        } else {
            data.extend((text.len() as u16).to_le_bytes());
            text.encode_utf16()
                .for_each(|unit| data.extend(unit.to_le_bytes()));
            data.extend([0, 0]);
        }
    }
    let mut pool = Vec::new();
    for word in [
        strings.len() as u32,
        0,
        if utf8 { 0x100 } else { 0 },
        28 + offsets.len() as u32,
        0,
    ] {
        pool.extend(word.to_le_bytes());
    }
    pool.extend(offsets);
    pool.extend(data);
    let mut out = chunk(0x0001, 28, &pool);
    write(root, &strings, &mut out);
    chunk(0x0003, 8, &out)
}

/// A zip of stored files, with `block` where an APK keeps its signature.
fn zip(files: &[(&str, &[u8])], block: &[u8]) -> Vec<u8> {
    let (mut out, mut directory) = (Vec::new(), Vec::new());
    for (name, content) in files {
        let sizes = [(content.len() as u32).to_le_bytes(); 2].concat();
        let at = out.len() as u32;
        out.extend(b"PK\x03\x04");
        out.extend([0; 14]);
        out.extend(&sizes);
        out.extend((name.len() as u16).to_le_bytes());
        out.extend([0; 2]);
        out.extend(name.bytes());
        out.extend(*content);
        directory.extend(b"PK\x01\x02");
        directory.extend([0; 16]);
        directory.extend(&sizes);
        directory.extend((name.len() as u16).to_le_bytes());
        directory.extend([0; 12]);
        directory.extend(at.to_le_bytes());
        directory.extend(name.bytes());
    }
    out.extend(block);
    let at = out.len() as u32;
    out.extend(&directory);
    out.extend(b"PK\x05\x06");
    out.extend([0; 6]);
    out.extend((files.len() as u16).to_le_bytes());
    out.extend((directory.len() as u32).to_le_bytes());
    out.extend(at.to_le_bytes());
    out.extend([0; 2]);
    out
}

fn prefixed(content: &[u8]) -> Vec<u8> {
    [&(content.len() as u32).to_le_bytes(), content].concat()
}

fn signing_block(certificate: &[u8]) -> Vec<u8> {
    let signed = [prefixed(b"digests"), prefixed(&prefixed(certificate))].concat();
    let signer = prefixed(&signed);
    let mut pair = 0x7109_871au32.to_le_bytes().to_vec();
    pair.extend(prefixed(&prefixed(&signer)));
    let mut pairs = (pair.len() as u64).to_le_bytes().to_vec();
    pairs.extend(pair);
    let size = (pairs.len() as u64 + 24).to_le_bytes();
    [&size[..], &pairs, &size, b"APK Sig Block 42"].concat()
}

#[test]
fn the_built_manifest_reads_the_same_as_the_merged_one() {
    let merged = xml::from_text(MANIFEST).unwrap();
    for utf8 in [true, false] {
        assert_eq!(xml::from_binary(&binary(&merged, utf8)).unwrap(), merged);
    }
}

#[test]
fn a_component_with_a_filter_and_no_exported_is_open() {
    let found = lines(MANIFEST);
    for line in [
        "receiver org.lib.Buttons exported=true",
        "activity org.example.app.Main exported=true",
        "service org.lib.Player exported=false",
        "uses-permission android.permission.READ_EXTERNAL_STORAGE maxSdkVersion=32",
    ] {
        assert!(found.contains(line), "{line} in {found:#?}");
    }
}

#[test]
fn anything_new_or_gone_is_a_difference() {
    let reviewed = lines(MANIFEST);
    assert!(matches(&reviewed, &reviewed));
    for (from, to) in [
        (
            r#""android.permission.INTERNET""#,
            r#""android.permission.CAMERA""#,
        ),
        (r#" android:maxSdkVersion="32""#, ""),
        (
            r#""org.lib.Player" android:exported="false""#,
            r#""org.lib.Player" android:exported="true""#,
        ),
        (r#" android:allowBackup="false""#, ""),
        (
            "<application ",
            r#"<application android:debuggable="true" "#,
        ),
        ("MEDIA_BUTTON", "VIEW"),
    ] {
        let changed = MANIFEST.replace(from, to);
        assert_ne!(changed, MANIFEST);
        assert!(!matches(&lines(&changed), &reviewed), "{from} to {to}");
    }
}

#[test]
fn a_baseline_can_explain_itself() {
    let text = "# why\n\n  permission a  \n";
    assert_eq!(baseline(text), BTreeSet::from(["permission a".to_string()]));
}

#[test]
fn a_report_names_the_file_its_signer_and_what_the_code_mentions() {
    let manifest = xml::from_text(MANIFEST).unwrap();
    let packed = binary(&manifest, true);
    let apk = Apk::parse(zip(
        &[
            ("AndroidManifest.xml", &packed),
            (
                "classes.dex",
                b"..Lio/sentry/Hub;..https://Ads.example.org/x",
            ),
            ("lib/arm64-v8a/libapp.so", b"\0http://known.example\0"),
        ],
        &signing_block(b"certificate"),
    ))
    .unwrap();
    assert_eq!(apk.certificates().unwrap(), [b"certificate"]);
    let hosts = r#"{"destinations": [{"host": "known.example"}]}"#;
    let text = report(
        "dist/a.apk",
        &apk,
        &manifest,
        &surface(&manifest),
        Some(hosts),
    )
    .unwrap();
    for part in [
        "Privacy report for a.apk\n",
        "Version:      1.2 (12)\n",
        // sha256 of "certificate"
        "Certificate:  SHA-256 03d6",
        "\n  Sentry\n",
        "\n  lib/arm64-v8a/libapp.so\n",
        "\n  ads.example.org (classes.dex) [not in the source review]\n",
        "\n  known.example (libapp.so)\n",
    ] {
        assert!(text.contains(part), "{part:?} in\n{text}");
    }
}

#[test]
fn an_unsigned_apk_has_no_certificate() {
    let apk = Apk::parse(zip(&[("a", b"b")], b"")).unwrap();
    assert!(apk.certificates().unwrap().is_empty());
}

#[test]
fn a_damaged_file_is_an_error_and_never_a_clean_report() {
    let packed = binary(&xml::from_text(MANIFEST).unwrap(), true);
    for cut in 0..packed.len() {
        assert!(xml::from_binary(&packed[..cut]).is_err(), "cut at {cut}");
    }
    let whole = zip(&[("AndroidManifest.xml", &packed)], &signing_block(b"c"));
    for at in 0..whole.len() {
        let mut broken = whole.clone();
        broken[at] ^= 0xff;
        // Any answer will do here, as long as it is one: no panic.
        if let Ok(apk) = Apk::parse(broken) {
            let _ = apk.certificates();
            let _ = apk
                .read("AndroidManifest.xml")
                .map(|m| xml::from_binary(&m));
        }
    }
}

#[test]
fn only_whole_addresses_count_as_hosts() {
    let mut found = BTreeMap::new();
    strings::hosts(
        "a",
        b"file://no.example https://.. http://localhost https://a.b.",
        &mut found,
    );
    assert_eq!(found.keys().collect::<Vec<_>>(), ["a.b"]);
}
