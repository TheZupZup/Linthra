//! What a built Linthra APK can access, read out of the APK itself.
//!
//!     apk_privacy report <apk> [--baseline <file>] [--hosts <file>]
//!     apk_privacy manifest <apk or merged AndroidManifest.xml> [--baseline <file>]
//!
//! `report` prints everything below and `manifest` only the manifest's lines.
//! With `--baseline`, a line the baseline doesn't have, or one it has that is
//! gone, ends the run with 1. A file that can't be read ends it with 2.

mod apk;
mod strings;
mod surface;
mod xml;

#[cfg(test)]
mod tests;

use apk::Apk;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::process::ExitCode;

const USAGE: &str =
    "usage: apk_privacy report|manifest <file> [--baseline <file>] [--hosts <file>]";

fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match run(&arguments) {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::from(1),
        Err(error) => {
            eprintln!("{error}");
            ExitCode::from(2)
        }
    }
}

fn run(arguments: &[String]) -> Result<bool, String> {
    let [command, path, options @ ..] = arguments else {
        return Err(USAGE.into());
    };
    let (mut baseline, mut hosts) = (None, None);
    for option in options.chunks(2) {
        match option {
            [name, file] if name == "--baseline" => baseline = Some(read_text(file)?),
            [name, file] if name == "--hosts" => hosts = Some(read_text(file)?),
            _ => return Err(USAGE.into()),
        }
    }
    let bytes = fs::read(path).map_err(|error| format!("{path}: {error}"))?;
    let lines = match command.as_str() {
        "report" => {
            let apk = Apk::parse(bytes).map_err(|error| format!("{path}: {error}"))?;
            let manifest = manifest_of(&apk)?;
            let lines = surface::surface(&manifest);
            print!(
                "{}",
                report(path, &apk, &manifest, &lines, hosts.as_deref())?
            );
            lines
        }
        "manifest" => {
            let manifest = if path.ends_with(".xml") {
                xml::from_text(&String::from_utf8_lossy(&bytes))?
            } else {
                manifest_of(&Apk::parse(bytes)?)?
            };
            let lines = surface::surface(&manifest);
            if baseline.is_none() {
                lines.iter().for_each(|line| println!("{line}"));
            }
            lines
        }
        _ => return Err(USAGE.into()),
    };
    Ok(baseline.is_none_or(|text| matches(&lines, &surface::baseline(&text))))
}

fn read_text(path: &str) -> Result<String, String> {
    fs::read_to_string(path).map_err(|error| format!("{path}: {error}"))
}

fn manifest_of(apk: &Apk) -> Result<xml::Element, String> {
    xml::from_binary(&apk.read("AndroidManifest.xml")?)
}

/// Says what differs on stderr, so a report on stdout stays a report.
fn matches(found: &BTreeSet<String>, reviewed: &BTreeSet<String>) -> bool {
    for line in found.difference(reviewed) {
        eprintln!("not in the baseline: {line}");
    }
    for line in reviewed.difference(found) {
        eprintln!("gone from the manifest: {line}");
    }
    let same = found == reviewed;
    if same {
        eprintln!("The manifest matches its baseline ({} lines).", found.len());
    } else {
        eprintln!(
            "The manifest is not the one that was reviewed. If the change is meant, \
             update the baseline in the same pull request and say why there."
        );
    }
    same
}

fn report(
    path: &str,
    apk: &Apk,
    manifest: &xml::Element,
    lines: &BTreeSet<String>,
    reviewed_hosts: Option<&str>,
) -> Result<String, String> {
    let name = path.rsplit('/').next().unwrap_or(path);
    let value = |name: &str| manifest.get(name).unwrap_or("(not set)").to_string();
    let sdk = |name: &str| {
        manifest
            .all("uses-sdk")
            .find_map(|uses| uses.get(name))
            .unwrap_or("(not set)")
    };
    let mut out = format!(
        "Privacy report for {name}\n\n\
         SHA-256:      {}\n\
         Package:      {}\n\
         Version:      {} ({})\n\
         Android:      {} and up, made for {}\n",
        hex(&Sha256::digest(apk.bytes())),
        value("package"),
        value("versionName"),
        value("versionCode"),
        sdk("minSdkVersion"),
        sdk("targetSdkVersion"),
    );
    let certificates = apk.certificates()?;
    if certificates.is_empty() {
        out += "Certificate:  none found (no v2 or v3 signature)\n";
    }
    for certificate in certificates {
        let print = hex(&Sha256::digest(certificate));
        out += &format!("Certificate:  SHA-256 {print}\n");
    }

    let mut dex = Vec::new();
    let mut native = Vec::new();
    for entry in apk.names() {
        if entry.starts_with("classes") && entry.ends_with(".dex") {
            dex.push(entry);
        } else if entry.starts_with("lib/") && entry.ends_with(".so") {
            native.push(entry);
        }
    }
    let mut sdks = BTreeSet::new();
    let mut hosts = BTreeMap::new();
    for entry in dex.iter().chain(&native) {
        let content = apk.read(entry)?;
        if dex.contains(entry) {
            sdks.extend(strings::sdks(&content));
        }
        let file = entry.rsplit('/').next().unwrap_or(entry);
        strings::hosts(file, &content, &mut hosts);
    }

    let listed: Vec<String> = sdks.iter().map(|sdk| sdk.to_string()).collect();
    out += &section("Known tracking, advertising or Google SDKs", &listed);
    let mut native: Vec<String> = native.into_iter().map(String::from).collect();
    native.sort();
    out += &section("Native libraries", &native);
    out += &section(
        "Permissions, and what other apps can reach",
        &lines.iter().cloned().collect::<Vec<_>>(),
    );
    let reviewed = reviewed_hosts.map(host_names).transpose()?;
    let addresses: Vec<String> = hosts
        .iter()
        .map(|(host, files)| {
            let files: Vec<&str> = files.iter().map(String::as_str).collect();
            let mark = match &reviewed {
                Some(known) if !known.contains(host) => " [not in the source review]",
                _ => "",
            };
            format!("{host} ({}){mark}", files.join(", "))
        })
        .collect();
    out += &section("Web addresses written in the code", &addresses);
    out += "\nAn address in this list is text found in the code: most are documentation\n\
            links, and being listed doesn't mean the app contacts it. The report can't\n\
            see an address put together at run time, or an SDK it has no name for.\n\
            Two texts stored side by side can also read as one address.\n\
            It reads the certificate without checking the signature.\n";
    Ok(out)
}

fn section(title: &str, lines: &[String]) -> String {
    let mut out = format!("\n{title}:\n");
    if lines.is_empty() {
        out += "  none\n";
    }
    for line in lines {
        out += &format!("  {line}\n");
    }
    out
}

/// The hosts in scripts/network_destinations.json.
fn host_names(json: &str) -> Result<BTreeSet<String>, String> {
    let inventory: serde_json::Value =
        serde_json::from_str(json).map_err(|error| error.to_string())?;
    let entries = inventory["destinations"]
        .as_array()
        .ok_or("no destinations in the host list")?;
    Ok(entries
        .iter()
        .filter_map(|entry| entry["host"].as_str())
        .map(String::from)
        .collect())
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
