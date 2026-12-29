//! What a WebDAV server answers when asked what is in a folder: a 207
//! `multistatus` document (RFC 4918), one `response` per file or folder.
//!
//! Read as it arrives, so a folder of thousands of files never sits in memory
//! as XML too. An answer that ends early is an error and never a short
//! listing: a later scan must not take the files it misses for deleted ones.

use std::io::{self, BufRead};

use quick_xml::events::Event;
use quick_xml::name::{Namespace, ResolveResult};
use quick_xml::NsReader;

use super::path::DavPath;

const DAV: Namespace = Namespace("DAV:");
pub(super) const OWNCLOUD: Namespace = Namespace("http://owncloud.org/ns");

/// How deep elements may nest. A listing needs six.
const MAX_DEPTH: usize = 64;

/// The properties a listing asks for, and nothing else: `allprop` makes
/// Nextcloud answer several times as much.
pub const REQUEST: &str = concat!(
    r#"<?xml version="1.0" encoding="utf-8"?>"#,
    r#"<D:propfind xmlns:D="DAV:"><D:prop>"#,
    "<D:resourcetype/><D:getcontentlength/><D:getcontenttype/>",
    "<D:getlastmodified/><D:getetag/>",
    "</D:prop></D:propfind>"
);

/// The same, with the property by which Nextcloud and ownCloud say what a
/// folder's ETag is worth (see [Resource::etag_covers_all]). The others would
/// only say for each file that they don't know it.
pub const REQUEST_WITH_PERMISSIONS: &str = concat!(
    r#"<?xml version="1.0" encoding="utf-8"?>"#,
    r#"<D:propfind xmlns:D="DAV:" xmlns:oc="http://owncloud.org/ns"><D:prop>"#,
    "<D:resourcetype/><D:getcontentlength/><D:getcontenttype/>",
    "<D:getlastmodified/><D:getetag/><oc:permissions/>",
    "</D:prop></D:propfind>"
);

/// A file or folder, as the server describes it.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Resource {
    /// Below the folder that was listed.
    pub path: DavPath,
    pub is_folder: bool,
    pub size: Option<u64>,
    pub content_type: Option<String>,
    /// As the server wrote them: they are only compared.
    pub modified: Option<String>,
    pub etag: Option<String>,
    /// What the account may do with it, in ownCloud's letters.
    pub permissions: Option<String>,
}

impl Resource {
    /// Whether the ETag of this folder changes with anything below it, at any
    /// depth. On Nextcloud and ownCloud it does, for the account's own files.
    /// Not for a disk mounted into them (`M`) or what someone shares (`S`):
    /// changes there are noticed only once the folder itself is looked into.
    /// Elsewhere an ETag, if any, is about the folder alone.
    pub fn etag_covers_all(&self) -> bool {
        self.is_folder
            && self.etag.is_some()
            && self
                .permissions
                .as_ref()
                .is_some_and(|letters| !letters.contains(['M', 'S']))
    }
}

/// A folder and what is directly in it.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Listing {
    /// Whether what was asked about is a folder at all.
    pub is_folder: bool,
    /// The folder's own entry, when there is one.
    pub itself: Option<Resource>,
    pub children: Vec<Resource>,
    /// Entries the server listed without being able to describe them.
    pub unreadable: usize,
}

/// Why a document isn't a listing.
#[derive(Debug)]
pub enum Unusable {
    /// Well-formed or not, it isn't WebDAV: a login page, say.
    NotMultistatus,
    /// It starts as one and breaks.
    Malformed,
    /// The connection failed while it was read.
    Io(io::Error),
}

/// Reads the answer to a listing of `asked`, a path from the server's root.
pub fn read(body: impl BufRead, asked: &DavPath) -> Result<Listing, Unusable> {
    let mut found = Vec::new();
    let mut unreadable = 0;
    for entry in entries(body)? {
        match entry.resource() {
            Some(resource) => found.push(resource),
            None => unreadable += 1,
        }
    }
    Ok(relative(found, unreadable, asked))
}

/// The elements whose place in the document matters.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Tag {
    Multistatus,
    Response,
    Href,
    Propstat,
    Status,
    Prop,
    ResourceType,
    Collection,
    Length,
    ContentType,
    Modified,
    Etag,
    Permissions,
    Other,
}

impl Tag {
    fn of(namespace: ResolveResult, local: &str) -> Self {
        if namespace == ResolveResult::Bound(OWNCLOUD) && local == "permissions" {
            return Tag::Permissions;
        }
        if namespace != ResolveResult::Bound(DAV) {
            return Tag::Other;
        }
        match local {
            "multistatus" => Tag::Multistatus,
            "response" => Tag::Response,
            "href" => Tag::Href,
            "propstat" => Tag::Propstat,
            "status" => Tag::Status,
            "prop" => Tag::Prop,
            "resourcetype" => Tag::ResourceType,
            "collection" => Tag::Collection,
            "getcontentlength" => Tag::Length,
            "getcontenttype" => Tag::ContentType,
            "getlastmodified" => Tag::Modified,
            "getetag" => Tag::Etag,
            _ => Tag::Other,
        }
    }
}

/// Properties the server gave, or a `propstat` being read.
#[derive(Debug, Default)]
struct Properties {
    is_folder: bool,
    size: Option<u64>,
    content_type: Option<String>,
    modified: Option<String>,
    etag: Option<String>,
    permissions: Option<String>,
}

/// One `response` element.
#[derive(Debug, Default)]
struct Entry {
    href: Option<String>,
    /// The status of the entry as a whole, when the server gives one instead
    /// of properties.
    refused: bool,
    /// Whether any group of properties was given.
    described: bool,
    properties: Properties,
}

impl Entry {
    fn resource(self) -> Option<Resource> {
        if self.refused || !self.described {
            return None;
        }
        Some(Resource {
            path: DavPath::parse(path_of(self.href?.trim()))?,
            is_folder: self.properties.is_folder,
            size: self.properties.size,
            content_type: self.properties.content_type,
            modified: self.properties.modified,
            etag: self.properties.etag,
            permissions: self.properties.permissions,
        })
    }
}

/// The path in an `href`, which is one alone or a whole URL. The address in a
/// URL is left out and never asked: behind a proxy it is often the inside
/// name of the server.
fn path_of(href: &str) -> &str {
    let path = match href.split_once("://") {
        Some((scheme, rest)) if !scheme.contains('/') => {
            rest.find('/').map_or("", |slash| &rest[slash..])
        }
        _ => href,
    };
    // Written escaped in a name, these can only end the path.
    path.split(['?', '#']).next().unwrap_or_default()
}

fn entries(body: impl BufRead) -> Result<Vec<Entry>, Unusable> {
    let mut reader = NsReader::from_reader(body);
    reader.config_mut().expand_empty_elements = true;
    let mut buffer = Vec::new();
    let mut open: Vec<Tag> = Vec::new();
    let mut text = String::new();
    let mut done = Vec::new();
    let mut entry = Entry::default();
    // The propstat being read, and whether its status says it was found.
    let mut group = (Properties::default(), true);
    let mut started = false;
    loop {
        buffer.clear();
        let (namespace, event) = reader
            .read_resolved_event_into(&mut buffer)
            .map_err(|e| unusable(e, started))?;
        match event {
            Event::Start(element) => {
                let tag = Tag::of(namespace, element.local_name().as_ref());
                if !started && tag != Tag::Multistatus {
                    return Err(Unusable::NotMultistatus);
                }
                started = true;
                if open.len() == MAX_DEPTH {
                    return Err(Unusable::Malformed);
                }
                match tag {
                    Tag::Response => entry = Entry::default(),
                    Tag::Propstat => group = (Properties::default(), true),
                    Tag::Collection if open.last() == Some(&Tag::ResourceType) => {
                        group.0.is_folder = true;
                    }
                    _ => {}
                }
                open.push(tag);
                text.clear();
            }
            Event::End(_) => {
                let Some(tag) = open.pop() else {
                    return Err(Unusable::Malformed);
                };
                let value = text.trim();
                let properties = &mut group.0;
                match (tag, open.last()) {
                    (Tag::Href, Some(Tag::Response)) => entry.href = Some(value.to_owned()),
                    (Tag::Status, Some(Tag::Response)) => entry.refused = !is_ok(value),
                    (Tag::Status, Some(Tag::Propstat)) => group.1 = is_ok(value),
                    (Tag::Length, Some(Tag::Prop)) => properties.size = value.parse().ok(),
                    (Tag::ContentType, Some(Tag::Prop)) => {
                        properties.content_type = given(value);
                    }
                    (Tag::Modified, Some(Tag::Prop)) => properties.modified = given(value),
                    (Tag::Etag, Some(Tag::Prop)) => properties.etag = given(value),
                    // Said even when empty: an account that may only look.
                    (Tag::Permissions, Some(Tag::Prop)) => {
                        properties.permissions = Some(value.to_owned());
                    }
                    (Tag::Propstat, Some(Tag::Response)) => {
                        let (properties, found) = std::mem::take(&mut group);
                        if found {
                            entry.described = true;
                            entry.add(properties);
                        }
                    }
                    (Tag::Response, Some(Tag::Multistatus)) => {
                        done.push(std::mem::take(&mut entry));
                    }
                    _ => {}
                }
                text.clear();
            }
            Event::Text(part) => text.push_str(&part.xml10_content()),
            Event::CData(part) => text.push_str(&part.xml10_content()),
            Event::GeneralRef(name) => {
                let character = match name.resolve_char_ref() {
                    Ok(Some(character)) => Some(character),
                    Ok(None) => entity(&name),
                    Err(_) => None,
                };
                // One the document would have to define itself, or none at
                // all. Never expanded: that is how a few bytes become
                // gigabytes.
                text.push(character.ok_or(Unusable::Malformed)?);
            }
            Event::Eof if !started => return Err(Unusable::NotMultistatus),
            Event::Eof if !open.is_empty() => return Err(Unusable::Malformed),
            Event::Eof => return Ok(done),
            _ => {}
        }
    }
}

impl Entry {
    /// Adds what one `propstat` gave to what the ones before it did.
    fn add(&mut self, more: Properties) {
        let all = &mut self.properties;
        all.is_folder |= more.is_folder;
        all.size = more.size.or(all.size);
        all.content_type = more.content_type.or(all.content_type.take());
        all.modified = more.modified.or(all.modified.take());
        all.etag = more.etag.or(all.etag.take());
        all.permissions = more.permissions.or(all.permissions.take());
    }
}

fn unusable(error: quick_xml::Error, started: bool) -> Unusable {
    match error {
        quick_xml::Error::Io(e) => Unusable::Io(
            std::sync::Arc::try_unwrap(e).unwrap_or_else(|shared| shared.kind().into()),
        ),
        _ if started => Unusable::Malformed,
        _ => Unusable::NotMultistatus,
    }
}

fn entity(name: &str) -> Option<char> {
    Some(match name {
        "amp" => '&',
        "lt" => '<',
        "gt" => '>',
        "quot" => '"',
        "apos" => '\'',
        _ => return None,
    })
}

fn given(value: &str) -> Option<String> {
    (!value.is_empty()).then(|| value.to_owned())
}

/// Whether a status line (`HTTP/1.1 200 OK`) says success.
fn is_ok(line: &str) -> bool {
    line.split_ascii_whitespace()
        .nth(1)
        .is_some_and(|code| code.len() == 3 && code.starts_with('2'))
}

/// The entries as seen from the folder that was listed.
///
/// The folder lists itself too. Usually under the path it was asked for, but
/// a proxy that maps one path onto another leaves the inside one in the
/// answer. The folder is then the entry all the others are in.
fn relative(found: Vec<Resource>, unreadable: usize, asked: &DavPath) -> Listing {
    let shallowest = found.iter().min_by_key(|r| r.path.depth());
    let (folder, itself) = match found.iter().find(|r| r.path == *asked) {
        Some(itself) => (asked.clone(), Some(itself)),
        None => match shallowest {
            None => (asked.clone(), None),
            Some(top) => {
                let depth = top.path.depth();
                let alone = found.iter().filter(|r| r.path.depth() == depth).count() == 1;
                if alone {
                    (top.path.clone(), Some(top))
                } else {
                    // It left itself out.
                    (top.path.parent(), None)
                }
            }
        },
    };
    let is_folder = itself.map_or(!found.is_empty(), |r| r.is_folder);
    let children = found
        .iter()
        .filter_map(|r| {
            let path = r.path.below(&folder)?;
            (path.depth() == 1).then(|| Resource { path, ..r.clone() })
        })
        .collect();
    Listing {
        is_folder,
        itself: itself.cloned(),
        children,
        unreadable,
    }
}
