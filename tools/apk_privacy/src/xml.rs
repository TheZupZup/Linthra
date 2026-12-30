//! A manifest as a tree of elements, from either form Android has: the text
//! the build merges, and the binary one inside an APK.

use crate::apk::{slice, u16_at, u32_at};

#[derive(Debug, Default, Clone, PartialEq)]
pub struct Element {
    pub name: String,
    pub attributes: Vec<(String, String)>,
    pub children: Vec<Element>,
}

/// What an attribute that points at a resource reads as. The text manifest has
/// `@xml/name` and the binary one a number, and only that it is set matters.
pub const RESOURCE: &str = "@resource";

impl Element {
    pub fn get(&self, name: &str) -> Option<&str> {
        self.attributes
            .iter()
            .find(|(key, _)| key == name)
            .map(|(_, value)| value.as_str())
    }

    pub fn all<'a>(&'a self, name: &'a str) -> impl Iterator<Item = &'a Element> {
        self.children.iter().filter(move |child| child.name == name)
    }
}

pub fn from_text(text: &str) -> Result<Element, String> {
    fn convert(node: roxmltree::Node) -> Element {
        Element {
            name: node.tag_name().name().into(),
            attributes: node
                .attributes()
                .map(|a| {
                    let value = if a.value().starts_with('@') {
                        RESOURCE
                    } else {
                        a.value()
                    };
                    (a.name().into(), value.into())
                })
                .collect(),
            children: node
                .children()
                .filter(roxmltree::Node::is_element)
                .map(convert)
                .collect(),
        }
    }
    let document = roxmltree::Document::parse(text).map_err(|error| error.to_string())?;
    Ok(convert(document.root_element()))
}

pub fn from_binary(bytes: &[u8]) -> Result<Element, String> {
    const STRINGS: u16 = 0x0001;
    const START: u16 = 0x0102;
    const END: u16 = 0x0103;
    if u16_at(bytes, 0)? != 0x0003 {
        return Err("the manifest is not Android's binary XML".into());
    }
    let mut strings = Vec::new();
    let mut open = vec![Element::default()];
    let mut at = u16_at(bytes, 2)? as usize;
    while at < bytes.len() {
        let kind = u16_at(bytes, at)?;
        let size = u32_at(bytes, at + 4)? as usize;
        if size < 8 {
            return Err("the manifest is damaged".into());
        }
        let chunk = slice(bytes, at, size)?;
        match kind {
            STRINGS => strings = string_pool(chunk)?,
            START => open.push(start_element(chunk, &strings)?),
            END => {
                let done = open.pop().unwrap_or_default();
                open.last_mut()
                    .ok_or("the manifest closes more than it opens")?
                    .children
                    .push(done);
            }
            _ => {}
        }
        at += size;
    }
    match (
        open.len(),
        open.pop().and_then(|mut top| top.children.pop()),
    ) {
        (1, Some(root)) => Ok(root),
        _ => Err("the manifest is cut short".into()),
    }
}

fn start_element(chunk: &[u8], strings: &[String]) -> Result<Element, String> {
    let string = |index: u32| -> Result<String, String> {
        match strings.get(index as usize) {
            Some(text) if !text.is_empty() => Ok(text.clone()),
            // Never skipped: an attribute nobody can name could be `exported`.
            _ => Err(format!("the manifest names nothing at {index}")),
        }
    };
    let body = u16_at(chunk, 2)? as usize;
    let mut element = Element {
        name: string(u32_at(chunk, body + 4)?)?,
        ..Element::default()
    };
    let first = body + u16_at(chunk, body + 8)? as usize;
    let step = u16_at(chunk, body + 10)? as usize;
    for index in 0..u16_at(chunk, body + 12)? as usize {
        let at = first + index * step;
        let data = u32_at(chunk, at + 16)?;
        let value = match slice(chunk, at + 15, 1)?[0] {
            0x01 | 0x07 => RESOURCE.into(),
            0x03 => strings
                .get(data as usize)
                .ok_or("the manifest points outside its strings")?
                .clone(),
            0x12 => (data != 0).to_string(),
            0x10 => (data as i32).to_string(),
            _ => format!("0x{data:x}"),
        };
        element
            .attributes
            .push((string(u32_at(chunk, at + 4)?)?, value));
    }
    Ok(element)
}

fn string_pool(chunk: &[u8]) -> Result<Vec<String>, String> {
    let header = u16_at(chunk, 2)? as usize;
    let count = u32_at(chunk, 8)? as usize;
    let utf8 = u32_at(chunk, 16)? & 0x100 != 0;
    let start = u32_at(chunk, 20)? as usize;
    (0..count)
        .map(|index| {
            let mut at = start + u32_at(chunk, header + index * 4)? as usize;
            if utf8 {
                // Two lengths, in characters then in bytes, one or two bytes each.
                at += if slice(chunk, at, 1)?[0] & 0x80 != 0 {
                    2
                } else {
                    1
                };
                let mut len = slice(chunk, at, 1)?[0] as usize;
                at += 1;
                if len & 0x80 != 0 {
                    len = (len & 0x7f) << 8 | slice(chunk, at, 1)?[0] as usize;
                    at += 1;
                }
                Ok(String::from_utf8_lossy(slice(chunk, at, len)?).into_owned())
            } else {
                let mut len = u16_at(chunk, at)? as usize;
                at += 2;
                if len & 0x8000 != 0 {
                    len = (len & 0x7fff) << 16 | u16_at(chunk, at)? as usize;
                    at += 2;
                }
                let units: Vec<u16> = slice(chunk, at, len * 2)?
                    .as_chunks::<2>()
                    .0
                    .iter()
                    .map(|two| u16::from_le_bytes(*two))
                    .collect();
                Ok(String::from_utf16_lossy(&units))
            }
        })
        .collect()
}
