//! What a person needs to tell whether a certificate is their server's own:
//! its fingerprint above all, which the server's admin page shows too.

use crate::cast::der::{self, tag, Element, Malformed, Reader};
use crate::hash::sha256_hex;

const SET: u8 = 0x31;
const COMMON_NAME: &[u8] = &[0x55, 0x04, 0x03];
const ORGANIZATION: &[u8] = &[0x55, 0x04, 0x0a];

/// How much of a name is shown: enough for any host, and not a wall of text
/// a server made up.
const MAX_NAME: usize = 100;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Certificate {
    /// SHA-256 of the whole certificate, in lowercase hex.
    pub sha256: String,
    /// Who it says it is for and who it says made it. Its own words: nothing
    /// vouches for them.
    pub subject: Option<String>,
    pub issuer: Option<String>,
    /// Seconds since 1970.
    pub not_before: Option<i64>,
    pub not_after: Option<i64>,
}

impl Certificate {
    /// Describes any certificate: one that can't be read has its fingerprint
    /// and nothing else.
    pub fn describe(bytes: &[u8]) -> Self {
        let (subject, issuer, valid) = read(bytes).unwrap_or_default();
        Certificate {
            sha256: sha256_hex(bytes),
            subject,
            issuer,
            not_before: valid.map(|(from, _)| from),
            not_after: valid.map(|(_, to)| to),
        }
    }
}

type Described = (Option<String>, Option<String>, Option<(i64, i64)>);

fn read(bytes: &[u8]) -> der::Result<Described> {
    let mut fields = Reader::new(bytes).sequence()?.sequence()?;
    fields.optional(0xa0)?; // Version.
    fields.expect(tag::INTEGER)?; // Serial number.
    fields.expect(tag::SEQUENCE)?; // Signature algorithm.
    let issuer = name(fields.sequence()?);
    let mut validity = fields.sequence()?;
    let from = der::time(&validity.any()?)?;
    let to = der::time(&validity.any()?)?;
    let subject = name(fields.sequence()?);
    Ok((subject, issuer, Some((from, to))))
}

/// The common name in a distinguished name, or the organization without one.
fn name(mut parts: Reader) -> Option<String> {
    let mut organization = None;
    while !parts.is_empty() {
        let (id, value) = attribute(&mut parts).ok()?;
        match id {
            COMMON_NAME => return text(&value),
            ORGANIZATION => organization = text(&value),
            _ => {}
        }
    }
    organization
}

fn attribute<'a>(parts: &mut Reader<'a>) -> Result<(&'a [u8], Element<'a>), Malformed> {
    let mut pair = Reader::new(parts.expect(SET)?.content).sequence()?;
    Ok((pair.expect(tag::OID)?.content, pair.any()?))
}

/// A name as text, without anything that could break the line it is shown on
/// or turn it around.
fn text(value: &Element) -> Option<String> {
    const BMP_STRING: u8 = 0x1e;
    let read = if value.tag == BMP_STRING {
        let units: Vec<u16> = value
            .content
            .as_chunks::<2>()
            .0
            .iter()
            .map(|pair| u16::from_be_bytes(*pair))
            .collect();
        String::from_utf16_lossy(&units)
    } else {
        String::from_utf8_lossy(value.content).into_owned()
    };
    let shown: String = read
        .chars()
        .filter(|c| !c.is_control() && !matches!(c, '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        .take(MAX_NAME)
        .collect();
    let shown = shown.trim();
    (!shown.is_empty()).then(|| shown.to_owned())
}
