//! A strict DER reader for the few structures a Cast certificate is made of.
//!
//! Definite, minimal lengths only, single-byte tags only, and every read is
//! bounds-checked: whatever a receiver sends either parses or is refused.

/// A tag this profile reads.
pub mod tag {
    pub const BOOLEAN: u8 = 0x01;
    pub const INTEGER: u8 = 0x02;
    pub const BIT_STRING: u8 = 0x03;
    pub const OCTET_STRING: u8 = 0x04;
    pub const NULL: u8 = 0x05;
    pub const OID: u8 = 0x06;
    pub const UTC_TIME: u8 = 0x17;
    pub const GENERALIZED_TIME: u8 = 0x18;
    pub const SEQUENCE: u8 = 0x30;
}

/// The input isn't the DER this profile accepts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Malformed;

pub type Result<T> = std::result::Result<T, Malformed>;

/// One element.
#[derive(Debug, Clone, Copy)]
pub struct Element<'a> {
    pub tag: u8,
    pub content: &'a [u8],
    /// The whole element as received, tag and length included: what a
    /// signature or a key hash is computed over.
    pub raw: &'a [u8],
}

/// Reads elements one after the other.
#[derive(Debug, Clone, Copy)]
pub struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self { rest: bytes }
    }

    pub fn is_empty(&self) -> bool {
        self.rest.is_empty()
    }

    /// Nothing may follow what was read.
    pub fn end(&self) -> Result<()> {
        self.rest.is_empty().then_some(()).ok_or(Malformed)
    }

    pub fn any(&mut self) -> Result<Element<'a>> {
        let input = self.rest;
        let [tag, first, after @ ..] = input else {
            return Err(Malformed);
        };
        if tag & 0x1f == 0x1f {
            return Err(Malformed); // A multi-byte tag.
        }
        let (length, header) = match first {
            0..=0x7f => (usize::from(*first), 2),
            // One to four length bytes, none of them needless.
            0x81..=0x84 => {
                let count = usize::from(first & 0x7f);
                let bytes = after.get(..count).ok_or(Malformed)?;
                let length = bytes
                    .iter()
                    .try_fold(0usize, |n, b| n.checked_mul(256)?.checked_add((*b).into()))
                    .ok_or(Malformed)?;
                if bytes[0] == 0 || length < 0x80 {
                    return Err(Malformed);
                }
                (length, 2 + count)
            }
            _ => return Err(Malformed),
        };
        let end = header.checked_add(length).ok_or(Malformed)?;
        let raw = input.get(..end).ok_or(Malformed)?;
        self.rest = &input[end..];
        Ok(Element {
            tag: *tag,
            content: &raw[header..],
            raw,
        })
    }

    pub fn expect(&mut self, tag: u8) -> Result<Element<'a>> {
        let element = self.any()?;
        (element.tag == tag).then_some(element).ok_or(Malformed)
    }

    /// The next element when it has `tag`; nothing is read otherwise.
    pub fn optional(&mut self, tag: u8) -> Result<Option<Element<'a>>> {
        if self.rest.first() == Some(&tag) {
            self.expect(tag).map(Some)
        } else {
            Ok(None)
        }
    }

    /// The content of a SEQUENCE, as a reader of its own.
    pub fn sequence(&mut self) -> Result<Reader<'a>> {
        Ok(Reader::new(self.expect(tag::SEQUENCE)?.content))
    }

    pub fn boolean(&mut self) -> Result<bool> {
        match self.expect(tag::BOOLEAN)?.content {
            [0x00] => Ok(false),
            [0xff] => Ok(true),
            _ => Err(Malformed),
        }
    }

    /// A non-negative INTEGER that fits 64 bits, or None for a larger one.
    pub fn unsigned(&mut self) -> Result<Option<u64>> {
        unsigned(self.expect(tag::INTEGER)?.content)
    }

    /// The bytes of a BIT STRING made of whole bytes.
    pub fn whole_bits(&mut self) -> Result<&'a [u8]> {
        match self.expect(tag::BIT_STRING)?.content {
            [0, bytes @ ..] => Ok(bytes),
            _ => Err(Malformed),
        }
    }
}

/// Reads an INTEGER's content as a `u64`: None when it is negative or too
/// large, an error when it isn't written minimally.
pub fn unsigned(content: &[u8]) -> Result<Option<u64>> {
    match content {
        [] => return Err(Malformed),
        [0, next, ..] if next & 0x80 == 0 => return Err(Malformed),
        [0xff, next, ..] if next & 0x80 != 0 => return Err(Malformed),
        [first, ..] if first & 0x80 != 0 => return Ok(None),
        _ => {}
    }
    let digits = content.strip_prefix(&[0]).unwrap_or(content);
    if digits.len() > 8 {
        return Ok(None);
    }
    Ok(Some(digits.iter().fold(0, |n, b| n << 8 | u64::from(*b))))
}

/// Reads a UTCTime or GeneralizedTime as DER writes them for certificates
/// (seconds present, `Z`), in seconds since 1970.
pub fn time(element: &Element) -> Result<i64> {
    let (year_digits, century) = match element.tag {
        tag::UTC_TIME => (2, None),
        tag::GENERALIZED_TIME => (4, Some(0)),
        _ => return Err(Malformed),
    };
    let text = element.content.strip_suffix(b"Z").ok_or(Malformed)?;
    if text.len() != year_digits + 10 || !text.iter().all(u8::is_ascii_digit) {
        return Err(Malformed);
    }
    let number = |range: std::ops::Range<usize>| {
        text[range]
            .iter()
            .fold(0i64, |n, d| n * 10 + i64::from(d - b'0'))
    };
    let written = number(0..year_digits);
    let year = match century {
        Some(_) => written,
        None if written < 50 => 2000 + written,
        None => 1900 + written,
    };
    let at = |n: usize| number(year_digits + n * 2..year_digits + n * 2 + 2);
    let (month, day, hour, minute, second) = (at(0), at(1), at(2), at(3), at(4));
    if !(1..=12).contains(&month)
        || !(1..=days_in_month(year, month)).contains(&day)
        || hour > 23
        || minute > 59
        || second > 59
    {
        return Err(Malformed);
    }
    Ok(((days_since_1970(year, month, day) * 24 + hour) * 60 + minute) * 60 + second)
}

fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

/// Days from 1970-01-01 to a date of the Gregorian calendar.
fn days_since_1970(year: i64, month: i64, day: i64) -> i64 {
    // Years start in March, so the leap day is the last of its year.
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let of_era = year.rem_euclid(400);
    let of_year = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    era * 146_097 + of_era * 365 + of_era / 4 - of_era / 100 + of_year - 719_468
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(tag: u8, text: &str) -> Result<i64> {
        time(&Element {
            tag,
            content: text.as_bytes(),
            raw: &[],
        })
    }

    #[test]
    fn times_are_read_as_unix_seconds() {
        assert_eq!(at(tag::UTC_TIME, "700101000000Z"), Ok(0));
        assert_eq!(at(tag::UTC_TIME, "491231235959Z"), Ok(2_524_607_999));
        assert_eq!(at(tag::UTC_TIME, "500101000000Z"), Ok(-631_152_000));
        assert_eq!(
            at(tag::GENERALIZED_TIME, "20240229120000Z"),
            Ok(1_709_208_000)
        );
    }

    #[test]
    fn times_that_do_not_exist_are_refused() {
        for text in [
            "20230229120000Z",
            "20231301000000Z",
            "20230100000000Z",
            "20230101240000Z",
            "20230101000000",
            "20230101000000+0",
            "2023010100000Z",
        ] {
            assert_eq!(at(tag::GENERALIZED_TIME, text), Err(Malformed), "{text}");
        }
    }

    #[test]
    fn lengths_must_be_definite_and_minimal() {
        for bytes in [
            &[0x30][..],
            &[0x30, 0x80, 0, 0],
            &[0x30, 0x81, 0x05, 0, 0, 0, 0, 0],
            &[0x30, 0x82, 0x00, 0x80],
            &[0x30, 0x03, 0, 0],
            &[0x30, 0x85, 1, 0, 0, 0, 0],
            &[0x30, 0x84, 0xff, 0xff, 0xff, 0xff],
            &[0x1f, 0x01, 0x00],
        ] {
            assert!(Reader::new(bytes).any().is_err(), "{bytes:02x?}");
        }
    }

    #[test]
    fn integers_must_be_minimal() {
        assert_eq!(unsigned(&[0]), Ok(Some(0)));
        assert_eq!(unsigned(&[0, 0x80]), Ok(Some(128)));
        assert_eq!(unsigned(&[0x80]), Ok(None));
        assert_eq!(
            unsigned(&[0, 0xff, 1, 1, 1, 1, 1, 1, 1]),
            Ok(Some(0xff01_0101_0101_0101))
        );
        assert_eq!(unsigned(&[1, 0, 0, 0, 0, 0, 0, 0, 0]), Ok(None));
        assert_eq!(unsigned(&[]), Err(Malformed));
        assert_eq!(unsigned(&[0, 1]), Err(Malformed));
        assert_eq!(unsigned(&[0xff, 0x80]), Err(Malformed));
    }
}
