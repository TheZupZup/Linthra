//! What the Flatpak build needs is declared, pinned and staged where the build
//! looks for it, so that it never reaches for the network.
//!
//! The rules answer with an error rather than fail on the spot, so that the
//! tests at the end can show each one refusing what it is there to refuse.

use std::collections::{BTreeMap, BTreeSet};

use linthra_guardrails::{file, files_under, lines, regex, Text};
use serde_json::{json, Value};

type Checked = Result<(), String>;

/// Fails with the rule's own words.
#[track_caller]
fn holds(checked: Checked) {
    if let Err(problem) = checked {
        panic!("{problem}");
    }
}

#[track_caller]
fn refused(checked: Checked, saying: &str) {
    let problem = checked.expect_err("this must be refused");
    assert!(
        problem.contains(saying),
        "refused for the wrong reason: {problem}"
    );
}

// Pinned sources.

fn is_hex(text: &str, lengths: &[usize]) -> bool {
    lengths.contains(&text.len())
        && text
            .bytes()
            .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
}

fn is_sha256(text: &str) -> bool {
    is_hex(text, &[64])
}

/// A full Git object name, SHA-1 or SHA-256. Only that identifies the exact
/// tree flatpak-builder checks out: an abbreviated hash, a tag or a branch
/// doesn't.
fn is_commit(text: &str) -> bool {
    is_hex(text, &[40, 64])
}

fn is_remote(url: &str) -> bool {
    url.starts_with("https://") || url.starts_with("http://")
}

/// A source fetched from the network is pinned to what it must hold: an archive
/// or a file by its SHA-256, a Git checkout by its commit. A tag can move
/// upstream, and the offline phase would then rebuild from other code without
/// noticing.
///
/// `get` reads one of the source's keys.
fn pinned<'a>(context: &str, get: impl Fn(&str) -> Option<&'a str>) -> Checked {
    let Some(url) = get("url").filter(|url| is_remote(url)) else {
        return Ok(());
    };
    match get("type") {
        Some("git") if !get("commit").is_some_and(is_commit) => Err(format!(
            "{context}: this git source is not pinned to a full commit: {url}"
        )),
        Some("archive" | "file") if !get("sha256").is_some_and(is_sha256) => Err(format!(
            "{context}: this source has no valid SHA-256 of its own: {url}"
        )),
        _ => Ok(()),
    }
}

fn json_sources_pinned(sources: &Value, context: &str) -> Checked {
    for source in objects(sources) {
        pinned(context, |key| source[key].as_str())?;
    }
    Ok(())
}

/// The same for every `sources` list of a generated module, at any depth.
fn module_sources_pinned(module: &Value, context: &str) -> Checked {
    match module {
        Value::Object(fields) => {
            if let Some(sources) = fields.get("sources") {
                json_sources_pinned(sources, context)?;
            }
            fields
                .values()
                .try_for_each(|child| module_sources_pinned(child, context))
        }
        Value::Array(items) => items
            .iter()
            .try_for_each(|child| module_sources_pinned(child, context)),
        _ => Ok(()),
    }
}

/// The objects of a list. Its strings, which name other files, are left out.
fn objects(list: &Value) -> impl Iterator<Item = &Value> {
    list.as_array()
        .into_iter()
        .flatten()
        .filter(|item| item.is_object())
}

// The manifest, which is read line by line.

/// A scalar without its quotes and trailing comment. `type: archive # note` is
/// still an archive, and would go unchecked if the note stayed on.
fn yaml_value(raw: &str) -> &str {
    let value = raw.split_once(" #").map_or(raw, |(value, _)| value).trim();
    ['"', '\'']
        .into_iter()
        .find_map(|quote| value.strip_prefix(quote)?.strip_suffix(quote))
        .unwrap_or(value)
}

fn indent(line: &str) -> usize {
    line.len() - line.trim_start().len()
}

/// The manifest is in block style. YAML's flow forms (`{a: b}`, `[a, b]`), its
/// anchors and its aliases say the same things in shapes the checks here would
/// walk straight past, so meeting one is itself the failure.
fn block_style(manifest: &str) -> Checked {
    let other_style = regex(r"[\[{]|(^|\s)[&*][A-Za-z0-9_-]+");
    for (index, line) in manifest.lines().enumerate() {
        let trimmed = line.trim();
        let content = trimmed
            .split_once(" #")
            .map_or(trimmed, |(content, _)| content);
        if !trimmed.starts_with('#') && other_style.is_match(content) {
            return Err(format!(
                "line {} of the manifest uses YAML flow style, an anchor or an \
                 alias, which these checks don't read: {line}\nRegenerate it in \
                 block style, or teach them that form first.",
                index + 1
            ));
        }
    }
    Ok(())
}

/// The mappings of the manifest's sequences, each with the line it starts on.
///
/// A mapping is gathered whole before any of its keys is read: YAML gives no
/// meaning to their order, so `- url:` followed by `type:` is the same source as
/// the other way round.
fn sequence_mappings(manifest: &str) -> Vec<(usize, Vec<&str>)> {
    let lines: Vec<&str> = manifest.lines().collect();
    let mut mappings = Vec::new();
    for (index, line) in lines.iter().enumerate() {
        let Some(first) = line.trim_start().strip_prefix("- ") else {
            continue;
        };
        let peers = lines[index + 1..]
            .iter()
            .filter(|peer| !peer.trim().is_empty())
            // A peer entry or an outdented key ends this mapping.
            .take_while(|peer| indent(peer) > indent(line))
            .copied();
        mappings.push((index + 1, std::iter::once(first).chain(peers).collect()));
    }
    mappings
}

fn manifest_sources_pinned(manifest: &str) -> Checked {
    block_style(manifest)?;
    for (line, mapping) in sequence_mappings(manifest) {
        pinned(&format!("manifest line {line}"), |key| {
            mapping
                .iter()
                .find_map(|entry| entry.trim().strip_prefix(key)?.strip_prefix(':'))
                .map(yaml_value)
        })?;
    }
    Ok(())
}

// Network access.

/// GLib takes an option's value joined (`--share=network`) or as the following
/// argument, so the grant can be spread over two entries of a list.
fn grants_network(argument: &str, next: Option<&str>) -> bool {
    argument.contains("--share=network") || (argument == "--share" && next == Some("network"))
}

/// Only the finished app may be given the network, in the top-level
/// finish-args. The build may not.
fn manifest_builds_offline(manifest: &str) -> Checked {
    block_style(manifest)?;

    let refuse = |index: usize, line: &str| {
        Err(format!(
            "line {} of the manifest gives the build network access: {line}",
            index + 1
        ))
    };
    let mut in_finish_args = false;
    // Only entries that follow each other in one sequence can form a split
    // option, so any other line clears this.
    let mut previous: Option<&str> = None;

    for (index, line) in manifest.lines().enumerate() {
        let trimmed = line.trim();
        // These end neither a block nor a sequence, so they don't hold the two
        // halves of a split option apart either.
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if !line.starts_with(' ') {
            in_finish_args = line == "finish-args:";
        }
        if in_finish_args {
            previous = None;
            continue;
        }
        let Some(entry) = trimmed.strip_prefix("- ") else {
            if trimmed.contains("--share=network") {
                return refuse(index, line);
            }
            previous = None;
            continue;
        };
        let argument = yaml_value(entry);
        if grants_network(argument, None)
            || previous.is_some_and(|previous| grants_network(previous, Some(argument)))
        {
            return refuse(index, line);
        }
        previous = Some(argument);
    }
    Ok(())
}

/// The same for a generated module, which has no finish-args: any grant it
/// holds is for the build.
fn module_builds_offline(module: &Value, context: &str) -> Checked {
    let refuse = || Err(format!("{context} gives the build network access"));
    match module {
        Value::String(text) if grants_network(text, None) => refuse(),
        Value::Array(items) => {
            let arguments: Vec<&str> = items.iter().filter_map(Value::as_str).collect();
            if arguments
                .windows(2)
                .any(|pair| grants_network(pair[0], Some(pair[1])))
            {
                return refuse();
            }
            items
                .iter()
                .try_for_each(|child| module_builds_offline(child, context))
        }
        Value::Object(fields) => fields
            .values()
            .try_for_each(|child| module_builds_offline(child, context)),
        _ => Ok(()),
    }
}

// Archives the build would otherwise download for itself.

struct NativeInput<'a> {
    label: &'a str,
    url: &'a str,
    sha256: &'a str,
    filename: &'a str,
    /// Where the build for one architecture looks for it.
    destination: &'a dyn Fn(&str) -> String,
}

/// The archive is declared for every architecture *and* lands exactly where the
/// build looks for it. A hash alone is not enough: staged anywhere else, the
/// build still reaches upstream.
fn staged(input: &NativeInput, sources: &Value, architectures: &BTreeSet<&str>) -> Checked {
    let label = input.label;
    let mut covered = BTreeSet::new();
    for source in objects(sources).filter(|source| source["url"] == input.url) {
        if source["sha256"] != input.sha256 {
            return Err(format!("{label} is not pinned to {}", input.sha256));
        }
        // With no dest-filename flatpak-builder keeps the URL's own.
        let filename = source["dest-filename"]
            .as_str()
            .or_else(|| input.url.rsplit('/').next());
        if filename != Some(input.filename) {
            return Err(format!("{label} does not land as {}", input.filename));
        }
        let only: Vec<&str> = only_architectures(source).collect();
        if only.is_empty() {
            return Err(format!(
                "{label} doesn't say which architecture it is for, so where it \
                 lands can't be checked"
            ));
        }
        for architecture in only {
            if source["dest"] != (input.destination)(architecture) {
                return Err(format!(
                    "{label} for {architecture} is not staged where the build \
                     looks for it"
                ));
            }
            covered.insert(architecture);
        }
    }
    if covered != *architectures {
        return Err(format!(
            "{label} is staged for {covered:?}, and the build is for {architectures:?}"
        ));
    }
    Ok(())
}

fn only_architectures(source: &Value) -> impl Iterator<Item = &str> {
    source["only-arches"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
}

/// Where Flutter builds for a Flatpak architecture. Plugins' CMake resolves its
/// downloads from there.
fn flutter_release_folder(architecture: &str) -> String {
    let folder = match architecture {
        "x86_64" => "x64",
        "aarch64" => "arm64",
        other => panic!("no Flutter build folder is known for {other}"),
    };
    format!("./build/linux/{folder}/release")
}

// The repository's own build.

fn manifest() -> Text {
    file("flatpak/io.github.thezupzup.linthra.yml")
}

fn linthra_module() -> Text {
    let manifest = manifest();
    let start = manifest.at("  - name: linthra\n");
    let end = manifest[start..]
        .find("\n  - name:")
        .map_or(manifest.len(), |length| start + length);
    Text::new("the manifest's linthra module", &manifest[start..end])
}

/// The `generated/...json` files the linthra module includes under `key`.
///
/// The manifest decides what gets built. A generated file it stopped including
/// stays on disk, where every check on it would still happily pass.
fn included(key: &str) -> Vec<String> {
    let module = linthra_module();
    let start = module.at(&format!("\n    {key}:\n")) + 1;
    let include = regex(r"^- (generated/\S+\.json)$");
    module[start..]
        .lines()
        .skip(1)
        .filter(|line| !line.trim().is_empty())
        .take_while(|line| indent(line) > 4)
        .filter_map(|line| Some(format!("flatpak/{}", &include.captures(line.trim())?[1])))
        .collect()
}

#[track_caller]
fn parsed(text: &str) -> Value {
    serde_json::from_str(text).expect("valid JSON")
}

/// The one generated source of this name that the linthra module includes.
#[track_caller]
fn generated_source(name: &str) -> Value {
    let paths = included("sources");
    let found: Vec<&String> = paths.iter().filter(|path| path.ends_with(name)).collect();
    assert_eq!(found.len(), 1, "exactly one {name} in {paths:?}");
    let sources = parsed(&file(found[0]));
    holds(json_sources_pinned(&sources, found[0]));
    sources
}

fn flutter_sdk() -> Value {
    let modules = included("modules");
    let found: Vec<&String> = modules
        .iter()
        .filter(|path| path.contains("flutter-sdk-"))
        .collect();
    assert_eq!(found.len(), 1, "exactly one Flutter SDK in {modules:?}");
    parsed(&file(found[0]))
}

#[test]
fn the_build_resolves_packages_before_it_starts_and_not_again() {
    file("flatpak/flatpak-flutter.yml").has_all(&[
        "flutter pub get --enforce-lockfile",
        "flutter build linux --release --no-pub",
    ]);
    linthra_module().has_in_order(&[
        "      - setup-flutter.sh",
        "      - flutter build linux --release --no-pub",
    ]);
}

#[test]
fn the_manifest_pins_its_sources_and_builds_offline() {
    let manifest = manifest();
    holds(manifest_sources_pinned(&manifest));
    holds(manifest_builds_offline(&manifest));
}

#[test]
fn the_generated_modules_are_the_ones_the_manifest_includes() {
    let on_disk: BTreeSet<String> = files_under("flatpak/generated/modules", &[".json"])
        .iter()
        .map(|module| module.name().to_owned())
        .collect();
    assert!(!on_disk.is_empty());
    assert_eq!(on_disk, included("modules").into_iter().collect());
}

#[test]
fn the_generated_modules_pin_their_sources_and_build_offline() {
    for module in files_under("flatpak/generated/modules", &[".json"]) {
        module.lacks("--share=network");
        let parsed = parsed(&module);
        holds(module_sources_pinned(&parsed, module.name()));
        holds(module_builds_offline(&parsed, module.name()));
    }
}

/// The SDK is a Git checkout, so its commit is the only thing that makes it
/// reproducible.
#[test]
fn the_flutter_sdk_is_one_pinned_checkout_that_works_offline() {
    let sdk = flutter_sdk();
    let setup: Vec<&Value> = objects(&sdk["sources"])
        .filter(|source| source["dest-filename"] == "setup-flutter.sh")
        .collect();
    assert_eq!(setup.len(), 1);
    assert!(setup[0]["commands"]
        .as_array()
        .expect("commands")
        .contains(&json!("flutter pub get --offline $@")));

    let checkouts: Vec<&Value> = objects(&sdk["sources"])
        .filter(|source| source["type"] == "git")
        .collect();
    assert_eq!(checkouts.len(), 1);
    assert_eq!(checkouts[0]["dest"], "flutter");
    assert!(checkouts[0]["url"].as_str().is_some_and(is_remote));
    assert!(checkouts[0]["commit"].as_str().is_some_and(is_commit));
}

/// Anything else would be a source nothing here checks.
#[test]
fn the_generated_sources_are_the_dart_packages_and_the_crates() {
    let mut names: Vec<String> = included("sources")
        .iter()
        .map(|path| path.rsplit('/').next().expect("a name").to_owned())
        .collect();
    names.sort();
    assert_eq!(names, ["cargo.json", "pubspec.json"]);
}

/// The hook's cargo build reads the crates from these archives instead of
/// crates.io, and must find the very ones Cargo.lock names.
#[test]
fn every_locked_crate_is_staged_with_its_own_checksum() {
    let sources = generated_source("/cargo.json");
    let staged: BTreeMap<&str, &str> = objects(&sources)
        .filter(|source| source["type"] == "archive")
        .map(|source| {
            let folder = source["dest"].as_str().expect("a folder");
            let name = folder.rsplit('/').next().expect("a name");
            (name, source["sha256"].as_str().expect("a checksum"))
        })
        .collect();

    let locked = regex(concat!(
        r#"name = "([^"]+)"\nversion = "([^"]+)"\n"#,
        r#"source = "registry\+[^"]+"\nchecksum = "([0-9a-f]{64})""#,
    ));
    let lockfile = file("native/linthra_core/Cargo.lock");
    let mut count = 0;
    for found in locked.captures_iter(&lockfile) {
        let name = format!("{}-{}", &found[1], &found[2]);
        assert_eq!(
            staged.get(&*name),
            Some(&&found[3]),
            "{name}: run ./scripts/regenerate_flatpak_sources.sh"
        );
        count += 1;
    }
    assert!(count > 0, "no crate found in Cargo.lock");
}

struct HostedPackage {
    /// Its name and version, as pub's cache names its folder.
    folder: String,
    sha256: String,
}

fn hosted_packages() -> Vec<HostedPackage> {
    let lockfile = file("pubspec.lock");
    let (_, packages) = lockfile
        .split_once("\npackages:\n")
        .expect("the lockfile lists its packages");
    let name = lines(r"^  (\w+):$");
    let starts: Vec<(usize, &str)> = name
        .captures_iter(packages)
        .map(|found| {
            let whole = found.get(0).expect("the match");
            (whole.start(), found.get(1).expect("a name").as_str())
        })
        .collect();

    let mut hosted = Vec::new();
    for (index, &(start, name)) in starts.iter().enumerate() {
        let end = starts
            .get(index + 1)
            .map_or(packages.len(), |&(next, _)| next);
        let package = Text::new(name, &packages[start..end]);
        if package.contains("source: hosted") {
            hosted.push(HostedPackage {
                folder: format!("{name}-{}", package.value(&regex(r#"version: "([^"]+)""#))),
                sha256: package.value(&regex(r#"sha256: "?(\w+)"#)).to_owned(),
            });
        }
    }
    assert!(!hosted.is_empty(), "no hosted package in pubspec.lock");
    hosted
}

/// `flutter pub get --offline` resolves packages from the first folder and
/// checks them against the second. Staged anywhere else, they are dead weight.
#[test]
fn every_locked_dart_package_is_staged_in_pubs_own_cache() {
    let sources = generated_source("/pubspec.json");
    let only = |what: &str, package: &HostedPackage, wanted: &dyn Fn(&Value) -> bool| {
        let found: Vec<&Value> = objects(&sources).filter(|source| wanted(source)).collect();
        assert_eq!(found.len(), 1, "{what} of {}", package.folder);
        found[0].clone()
    };
    for package in hosted_packages() {
        let folder = format!(".pub-cache/hosted/pub.dev/{}", package.folder);
        let archive = only("the archive", &package, &|source| {
            source["type"] == "archive" && source["dest"] == *folder
        });
        assert_eq!(archive["sha256"], *package.sha256, "{}", package.folder);

        let hash_file = format!("{}.sha256", package.folder);
        let hash = only("the hash", &package, &|source| {
            source["type"] == "inline"
                && source["dest"] == ".pub-cache/hosted-hashes/pub.dev"
                && source["dest-filename"] == *hash_file
        });
        assert_eq!(hash["contents"], *package.sha256, "{}", package.folder);
    }
}

/// media_kit_libs_linux would download this allocator from CMake. That is
/// switched off, and the archive is staged where it would look for it, so the
/// two can't drift apart unnoticed.
#[test]
fn media_kits_allocator_is_switched_off_and_staged() {
    file("linux/CMakeLists.txt").has("MIMALLOC_USE_STATIC_LIBS OFF");

    // From the SDK, which says what the build is for. Taken from the archives
    // checked here, it would shrink along with them.
    let sdk = flutter_sdk();
    let architectures: BTreeSet<&str> = objects(&sdk["sources"])
        .flat_map(only_architectures)
        .collect();
    assert!(!architectures.is_empty());

    let sources = generated_source("/pubspec.json");
    let archive_name = regex(r"^mimalloc-[0-9][0-9.]*\.tar\.gz$");
    let archives: BTreeSet<(&str, &str)> = objects(&sources)
        .filter_map(|source| Some((source["url"].as_str()?, source["dest-filename"].as_str()?)))
        .filter(|(_, filename)| archive_name.is_match(filename))
        .collect();
    assert_eq!(archives.len(), 1, "one mimalloc archive: {archives:?}");
    let (url, filename) = *archives.first().expect("one archive");
    let sha256 = objects(&sources)
        .find(|source| source["url"] == url)
        .and_then(|source| source["sha256"].as_str())
        .expect("a checksum");

    holds(staged(
        &NativeInput {
            label: "mimalloc",
            url,
            sha256,
            filename,
            destination: &flutter_release_folder,
        },
        &sources,
        &architectures,
    ));
}

// The script that builds it twice: once to download, once with the network off.

const BUILDER: &str = "\"${BUILDER[@]}\"";

/// The app module stages the whole checkout, so a build tree left on the host
/// reaches the sandbox as *source*. Neither --disable-cache nor
/// --disable-download keeps it out, so the script refuses before it fetches
/// anything rather than report a pass that proves less.
#[test]
fn the_smoke_test_refuses_a_checkout_with_build_artifacts() {
    let smoke = file("scripts/flatpak_offline_build_smoke.sh");
    let before = Text::new("the smoke test's start", &smoke[..smoke.at(BUILDER)]);
    before.has("host build artifacts");
    let refused: BTreeSet<&str> = before
        .value(&regex(r"for\s+artifact\s+in\s+([^;\n]+);\s*do"))
        .split_whitespace()
        .collect();
    assert_eq!(
        refused,
        BTreeSet::from(["build", ".dart_tool", ".pub-cache"])
    );
}

#[test]
fn the_smoke_test_downloads_first_and_builds_without_the_network() {
    let smoke = file("scripts/flatpak_offline_build_smoke.sh");
    let calls: Vec<Text> = smoke
        .split(BUILDER)
        .skip(1)
        .map(|tail| tail.split("\n\n").next().unwrap_or(tail))
        .map(|call| Text::new("a call of flatpak-builder", call))
        .collect();
    let [download, build] = &calls[..] else {
        panic!("{} calls of flatpak-builder, not 2", calls.len());
    };
    download
        .has("--download-only")
        .lacks_all(&["--disable-cache", "--disable-download"]);
    build
        .has_all(&["--disable-cache", "--disable-download"])
        .lacks("--download-only");
}

// The rules above, on what each is there to refuse.

const SHA256: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
const NO_SHA256: &str = "no valid SHA-256";
const NO_COMMIT: &str = "not pinned to a full commit";
const OTHER_STYLE: &str = "flow style";
const NETWORK: &str = "network access";

#[test]
fn a_manifest_source_needs_a_hash_of_its_own() {
    refused(
        manifest_sources_pinned(&format!(
            "sources:
  - type: archive
    url: https://example.invalid/first.tar.gz
  - type: archive
    url: https://example.invalid/second.tar.gz
    sha256: {SHA256}
"
        )),
        "line 2: this source has no valid SHA-256",
    );
    holds(manifest_sources_pinned(&format!(
        "sources:
  - url: 'https://example.invalid/first.tar.gz'
    sha256: \"{SHA256}\" # as published
    type: archive
"
    )));
}

#[test]
fn a_manifest_source_is_recognised_however_it_is_written() {
    for (source, saying) in [
        (
            "  - url: https://example.invalid/first.tar.gz\n    type: archive\n",
            NO_SHA256,
        ),
        (
            "  - url: https://github.com/flutter/flutter.git\n    type: git\n    tag: '3.44.7'\n",
            NO_COMMIT,
        ),
        (
            "  - type: git\n    url: https://github.com/flutter/flutter.git\n    tag: 3.44.7\n",
            NO_COMMIT,
        ),
        (
            "  - type: archive # pinned upstream\n    url: https://example.invalid/first.tar.gz\n",
            NO_SHA256,
        ),
        // The same in a form these checks don't read.
        (
            "  - {type: archive, url: 'https://example.invalid/first.tar.gz'}\n",
            OTHER_STYLE,
        ),
    ] {
        refused(
            manifest_sources_pinned(&format!("sources:\n{source}")),
            saying,
        );
    }
    refused(
        manifest_sources_pinned(&format!(
            "sources: &shared
  - type: archive
    url: https://example.invalid/first.tar.gz
    sha256: {SHA256}
"
        )),
        OTHER_STYLE,
    );
}

#[test]
fn a_generated_source_is_pinned_too() {
    let url = "https://github.com/flutter/flutter.git";
    let check = |source: Value| json_sources_pinned(&json!([source]), "a fixture");
    refused(
        check(json!({"type": "file", "url": "https://example.invalid/sqlite.tar.gz"})),
        NO_SHA256,
    );
    // The tag can move upstream.
    refused(
        check(json!({"type": "git", "url": url, "tag": "3.44.7", "dest": "flutter"})),
        NO_COMMIT,
    );
    refused(
        check(json!({"type": "git", "url": url, "commit": "84fc5cbb22"})),
        NO_COMMIT,
    );
    holds(check(json!({
        "type": "git", "url": url, "tag": "3.44.7", "commit": &SHA256[..40],
    })));
}

#[test]
fn a_hashed_archive_in_the_wrong_place_is_refused() {
    let url = "https://example.invalid/2026/sqlite-autoconf-3520000.tar.gz";
    // Where CMake's FetchContent looks before it downloads.
    let destination = |architecture: &str| {
        let folder = flutter_release_folder(architecture);
        format!("{folder}/_deps/sqlite3-subbuild/sqlite3-populate-prefix/src")
    };
    let source = |dest: Value| {
        json!([{
            "type": "file",
            "only-arches": ["x86_64"],
            "url": url,
            "sha256": SHA256,
            "dest": dest,
        }])
    };
    let check = |sources: Value, architectures: &[&str]| {
        let input = NativeInput {
            label: "SQLite",
            url,
            sha256: SHA256,
            filename: "sqlite-autoconf-3520000.tar.gz",
            destination: &destination,
        };
        staged(&input, &sources, &architectures.iter().copied().collect())
    };

    let right = json!(destination("x86_64"));
    holds(check(source(right.clone()), &["x86_64"]));
    for wrong in [json!("./build/linux/x64/release"), Value::Null] {
        refused(check(source(wrong), &["x86_64"]), "not staged where");
    }
    // Only one of the architectures the build is for.
    refused(
        check(source(right), &["x86_64", "aarch64"]),
        "the build is for",
    );
}

/// A manifest whose one module has this as its build arguments, after the
/// `build-args:` key.
fn with_build_args(build_args: &str) -> String {
    format!(
        "finish-args:
  - --share=network
modules:
  - name: native
    build-options:
      build-args:{build_args}
"
    )
}

#[test]
fn a_network_grant_to_the_build_is_refused_however_it_is_written() {
    for build_args in [
        "\n        - --share=network",
        "\n        - --share\n        - network",
        // Neither of these ends a sequence.
        "\n        - --share\n\n        # keep the sandbox permissive\n        - network",
        "\n        - --share\n        - network # needed for the fetch",
        " --share=network",
    ] {
        refused(
            manifest_builds_offline(&with_build_args(build_args)),
            NETWORK,
        );
    }
    refused(
        manifest_builds_offline(&with_build_args(" [--share, network]")),
        OTHER_STYLE,
    );
    let module = |arguments: Value| json!({"build-options": {"build-args": arguments}});
    for arguments in [json!(["--share", "network"]), json!(["--share=network"])] {
        refused(
            module_builds_offline(&module(arguments), "a fixture"),
            NETWORK,
        );
    }

    // Another grant is fine, and so is the network for the finished app.
    let other = with_build_args("\n        - --share\n        - ipc");
    holds(manifest_builds_offline(&other));
    holds(manifest_builds_offline(
        &other.replace("  - --share=network", "  - --share\n  - network"),
    ));
    holds(module_builds_offline(
        &module(json!(["--share", "ipc"])),
        "a fixture",
    ));
}
