//! Which folders a scan walks and which of them owns a track, as
//! `LocalMusicRoots` and `FolderLocation.parse` (lib/core/sources/local/)
//! decided it: test/fixtures/local_roots_cases.txt holds what the Dart rules
//! answered.
//!
//! Selections are compared three ways. Filesystem paths nest by their path,
//! as `package:path` reads a POSIX path. Android's SAF trees nest only on
//! shared storage (`com.android.externalstorage.documents`), whose tree ids
//! are `volume:path`: `primary:Music` holds `primary:Music/Rock`. Any other
//! tree, and the MediaStore sentinel, is compared literally.
//!
//! A relative path is read against the working directory, as `package:path`
//! does, so callers pass it in (`cwd`).

use crate::dart_str;
use crate::diagnostics::uri;

/// The persisted sentinel for Android's device-wide music library.
pub const MEDIA_STORE: &str = "mediastore://audio";

const SHARED_STORAGE_TREES: &str = "content://com.android.externalstorage.documents/tree/";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    FilesystemPath,
    ContentUri,
    AndroidMediaStore,
}

/// `FolderLocation.parse(raw).kind`: the sentinel first, then anything Dart's
/// `Uri.tryParse` reads with a `content` scheme, then a filesystem path.
pub fn kind(raw: &str) -> Kind {
    if raw == MEDIA_STORE {
        return Kind::AndroidMediaStore;
    }
    match uri::parse(raw) {
        Some(parsed) if parsed.scheme == "content" => Kind::ContentUri,
        _ => Kind::FilesystemPath,
    }
}

fn is_path(raw: &str) -> bool {
    kind(raw) == Kind::FilesystemPath
}

/// `LocalMusicRoots.canonicalize`: blank is no folder, and a filesystem path
/// is normalized with its trailing whitespace kept (on Linux it is part of
/// the folder's name).
pub fn canonicalize(root: &str) -> String {
    let trimmed = dart_str::trim(root);
    if trimmed.is_empty() {
        return String::new();
    }
    if !is_path(trimmed) {
        return trimmed.to_owned();
    }
    normalize_path(root.trim_start_matches(dart_str::is_space))
}

/// `LocalMusicRoots.normalize`: blanks, duplicates and folders inside
/// another selected one are dropped, the outermost one kept, in the user's
/// order.
pub fn normalize(roots: &[String], cwd: &str) -> Vec<String> {
    let mut kept: Vec<String> = Vec::new();
    for raw in roots {
        let root = canonicalize(raw);
        if root.is_empty() {
            continue;
        }
        if kept.iter().any(|existing| covers(existing, &root, cwd)) {
            continue;
        }
        kept.retain(|existing| !covers(&root, existing, cwd));
        kept.push(root);
    }
    kept
}

/// `LocalMusicRoots.owns`: whether `root` is the folder `path_or_uri` was
/// scanned from, or an ancestor of it.
pub fn owns(root: &str, path_or_uri: &str, cwd: &str) -> bool {
    owns_canonical(&canonicalize(root), path_or_uri, cwd)
}

fn owns_canonical(root: &str, path_or_uri: &str, cwd: &str) -> bool {
    if root.is_empty() {
        return false;
    }
    if !is_path(root) {
        return path_or_uri == root
            || path_or_uri
                .strip_prefix(root)
                .is_some_and(|rest| rest.starts_with('/'));
    }
    if !is_path(path_or_uri) {
        return false;
    }
    let path = normalize_path(path_or_uri);
    path == root || is_within(root, &path, cwd)
}

/// `LocalMusicRoots.ownerOf`: the deepest of `roots` that owns
/// `path_or_uri`, as it canonicalizes, or None for a track no selected
/// folder covers.
pub fn owner_of(path_or_uri: &str, roots: &[String], cwd: &str) -> Option<String> {
    let mut owner: Option<String> = None;
    for root in roots {
        let canonical = canonicalize(root);
        if !owns_canonical(&canonical, path_or_uri, cwd) {
            continue;
        }
        // Dart compares lengths in UTF-16 code units.
        if owner
            .as_ref()
            .is_none_or(|o| utf16_len(&canonical) > utf16_len(o))
        {
            owner = Some(canonical);
        }
    }
    owner
}

/// `LocalMusicRoots.isCoveredBy`: whether adding `root` to `roots` would
/// change nothing.
pub fn is_covered_by(root: &str, roots: &[String], cwd: &str) -> bool {
    let candidate = canonicalize(root);
    if candidate.is_empty() {
        return true;
    }
    roots
        .iter()
        .any(|existing| covers(&canonicalize(existing), &candidate, cwd))
}

fn utf16_len(text: &str) -> usize {
    text.encode_utf16().count()
}

/// Whether `outer` is `inner` or contains it.
fn covers(outer: &str, inner: &str, cwd: &str) -> bool {
    if outer.is_empty() || inner.is_empty() {
        return false;
    }
    if outer == inner {
        return true;
    }
    if let (Some(outer_tree), Some(inner_tree)) =
        (shared_storage_tree(outer), shared_storage_tree(inner))
    {
        // `primary:` is the volume's root; any other folder's children are
        // `<folder>/...`.
        return inner_tree == outer_tree
            || if outer_tree.ends_with(':') {
                inner_tree.starts_with(&outer_tree)
            } else {
                inner_tree
                    .strip_prefix(&outer_tree)
                    .is_some_and(|rest| rest.starts_with('/'))
            };
    }
    if !is_path(outer) || !is_path(inner) {
        return false;
    }
    is_within(outer, inner, cwd)
}

/// The tree id of a SAF tree on shared storage (`primary:Music`), or None
/// for anything else, a document inside a tree included.
fn shared_storage_tree(uri: &str) -> Option<String> {
    let encoded = uri.strip_prefix(SHARED_STORAGE_TREES)?;
    if encoded.is_empty() || encoded.contains('/') {
        return None;
    }
    decode_component(encoded)
}

/// Dart's `Uri.decodeComponent`, None where it throws: a character outside
/// ASCII, a `%` not followed by two hex digits, bytes that aren't UTF-8. A
/// `+` stays a `+`.
pub(super) fn decode_component(text: &str) -> Option<String> {
    if !text.contains('%') && text.is_ascii() {
        return Some(text.to_owned());
    }
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b > 127 {
            return None;
        }
        if b == b'%' {
            let hi = hex(*bytes.get(i + 1)?)?;
            let lo = hex(*bytes.get(i + 2)?)?;
            out.push(hi << 4 | lo);
            i += 3;
        } else {
            out.push(b);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

fn hex(b: u8) -> Option<u8> {
    (b as char).to_digit(16).map(|d| d as u8)
}

/// `package:path`'s POSIX `normalize`: `.` and empty segments go, `..`
/// takes the segment before it (above an absolute root it goes too, in a
/// relative path it stays), no trailing separator, `.` for nothing.
pub fn normalize_path(path: &str) -> String {
    let absolute = path.starts_with('/');
    let parts = segments(path);
    match (absolute, parts.is_empty()) {
        (true, _) => format!("/{}", parts.join("/")),
        (false, true) => ".".to_owned(),
        (false, false) => parts.join("/"),
    }
}

fn segments(path: &str) -> Vec<&str> {
    let absolute = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    let mut leading_doubles = 0;
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                if parts.pop().is_none() {
                    leading_doubles += 1;
                }
            }
            _ => parts.push(part),
        }
    }
    if !absolute {
        let mut with_doubles = vec![".."; leading_doubles];
        with_doubles.extend(parts);
        return with_doubles;
    }
    parts
}

/// `package:path`'s `isWithin`: `child` lies strictly under `parent`. A
/// relative path on one side is read against `cwd` first.
pub fn is_within(parent: &str, child: &str, cwd: &str) -> bool {
    let (parent, child) = (absolute(parent, cwd), absolute(child, cwd));
    let (parent, child) = (segments(&parent), segments(&child));
    child.len() > parent.len() && child[..parent.len()] == parent[..]
}

fn absolute(path: &str, cwd: &str) -> String {
    if path.starts_with('/') {
        path.to_owned()
    } else {
        format!("{cwd}/{path}")
    }
}
