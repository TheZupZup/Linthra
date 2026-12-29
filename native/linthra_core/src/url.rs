//! Writing URLs as Dart's `Uri` wrote them, for the server clients: a query
//! as `Uri.replace(queryParameters:)` encodes one, a path segment as
//! `Uri.parse` normalizes one, a component as `Uri.encodeComponent` writes
//! one.

const HEX: &[u8; 16] = b"0123456789ABCDEF";

pub(crate) fn push_escaped(out: &mut String, b: u8) {
    out.push('%');
    out.push(char::from(HEX[usize::from(b >> 4)]));
    out.push(char::from(HEX[usize::from(b & 0xf)]));
}

pub(crate) fn is_unreserved(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~')
}

/// A query being written.
#[derive(Default)]
pub struct Query(String);

impl Query {
    /// `name=value`, or the name alone for an empty value, as Dart writes it.
    pub fn add(&mut self, name: &str, value: &str) {
        if !self.0.is_empty() {
            self.0.push('&');
        }
        query_component(&mut self.0, name);
        if !value.is_empty() {
            self.0.push('=');
            query_component(&mut self.0, value);
        }
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

/// Appends `text` as a query component: ASCII letters, digits and `-._~` as
/// they are, a space as `+`, every other UTF-8 byte as `%XX`.
pub fn query_component(out: &mut String, text: &str) {
    for b in text.bytes() {
        match b {
            _ if is_unreserved(b) => out.push(char::from(b)),
            b' ' => out.push('+'),
            _ => push_escaped(out, b),
        }
    }
}

/// Appends `text` as `Uri.encodeComponent` writes it: ASCII letters, digits
/// and `-_.!~*'()` as they are, every other UTF-8 byte as `%XX`.
pub fn component(out: &mut String, text: &str) {
    for b in text.bytes() {
        if b.is_ascii_alphanumeric()
            || matches!(
                b,
                b'-' | b'_' | b'.' | b'!' | b'~' | b'*' | b'\'' | b'(' | b')'
            )
        {
            out.push(char::from(b));
        } else {
            push_escaped(out, b);
        }
    }
}

/// Appends `text` as one path segment, as `Uri.parse` normalizes a path:
/// unreserved characters, sub-delimiters, `:` and `@` as they are; an escape
/// already there kept, decoded when it stands for an unreserved character,
/// its hex uppercased; every other UTF-8 byte as `%XX`. Unlike a path given
/// to `Uri.parse` whole, a `/`, `?` or `#` is escaped too: a segment can't
/// split the path or start a query.
pub fn path_segment(out: &mut String, text: &str) {
    let bytes = text.as_bytes();
    let mut i = 0;
    while let Some(&b) = bytes.get(i) {
        let escape = match (bytes.get(i + 1), bytes.get(i + 2)) {
            (Some(h), Some(l)) if b == b'%' && h.is_ascii_hexdigit() && l.is_ascii_hexdigit() => {
                Some(hex_value(*h) << 4 | hex_value(*l))
            }
            _ => None,
        };
        match escape {
            Some(decoded) if is_unreserved(decoded) => {
                out.push(char::from(decoded));
                i += 3;
                continue;
            }
            Some(decoded) => {
                push_escaped(out, decoded);
                i += 3;
                continue;
            }
            None => {}
        }
        if is_unreserved(b)
            || matches!(
                b,
                b'!' | b'$'
                    | b'&'
                    | b'\''
                    | b'('
                    | b')'
                    | b'*'
                    | b'+'
                    | b','
                    | b';'
                    | b'='
                    | b':'
                    | b'@'
            )
        {
            out.push(char::from(b));
        } else {
            push_escaped(out, b);
        }
        i += 1;
    }
}

pub(crate) fn hex_value(digit: u8) -> u8 {
    match digit {
        b'0'..=b'9' => digit - b'0',
        b'a'..=b'f' => digit - b'a' + 10,
        _ => digit - b'A' + 10,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn segment(text: &str) -> String {
        let mut out = String::new();
        path_segment(&mut out, text);
        out
    }

    #[test]
    fn a_segment_reads_as_dart_normalized_it() {
        assert_eq!(segment("!$&'()*,;=:@"), "!$&'()*,;=:@");
        assert_eq!(
            segment("a b[]{}^`|\"<>\\"),
            "a%20b%5B%5D%7B%7D%5E%60%7C%22%3C%3E%5C"
        );
        assert_eq!(segment("%41%7e%2f%3a"), "A~%2F%3A");
        assert_eq!(segment("100%"), "100%25");
        assert_eq!(segment("%zz%2"), "%25zz%252");
        assert_eq!(segment("caf\u{e9}"), "caf%C3%A9");
    }

    #[test]
    fn a_segment_never_splits_the_path() {
        assert_eq!(segment("a/b?c#d"), "a%2Fb%3Fc%23d");
    }
}
