//! Cast channel messages, and how they are cut out of a stream of bytes: a
//! four-byte big-endian length, then that much protobuf.

use super::proto::{self, Malformed, Writer};

/// The largest message either side may send, the limit every Cast sender uses.
const MAX_MESSAGE: usize = 64 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Payload {
    Text(String),
    Binary(Vec<u8>),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Message {
    pub source: String,
    pub destination: String,
    pub namespace: String,
    pub payload: Payload,
}

impl Message {
    /// The message as it goes on the wire.
    pub fn frame(&self) -> Vec<u8> {
        let message = Writer::default()
            .varint(1, 0) // CASTV2_1_0
            .bytes(2, self.source.as_bytes())
            .bytes(3, self.destination.as_bytes())
            .bytes(4, self.namespace.as_bytes());
        let body = match &self.payload {
            Payload::Text(text) => message.varint(5, 0).bytes(6, text.as_bytes()),
            Payload::Binary(bytes) => message.varint(5, 1).bytes(7, bytes),
        }
        .done();
        let mut frame = (body.len() as u32).to_be_bytes().to_vec();
        frame.extend_from_slice(&body);
        frame
    }

    fn read(body: &[u8]) -> Result<Self, Malformed> {
        let (mut source, mut destination, mut namespace) = (None, None, None);
        let (mut kind, mut text, mut binary) = (None, None, None);
        for field in proto::fields(body) {
            match field? {
                (2, value) => source = Some(value.text()?.to_owned()),
                (3, value) => destination = Some(value.text()?.to_owned()),
                (4, value) => namespace = Some(value.text()?.to_owned()),
                (5, value) => kind = Some(value.varint()?),
                (6, value) => text = Some(value.text()?.to_owned()),
                (7, value) => binary = Some(value.bytes()?.to_vec()),
                _ => {}
            }
        }
        let payload = match kind {
            Some(0) => text.map(Payload::Text),
            Some(1) => binary.map(Payload::Binary),
            _ => None,
        };
        Ok(Message {
            source: source.ok_or(Malformed)?,
            destination: destination.ok_or(Malformed)?,
            namespace: namespace.ok_or(Malformed)?,
            payload: payload.ok_or(Malformed)?,
        })
    }
}

/// Puts messages back together from however the bytes arrive.
#[derive(Debug, Default)]
pub struct Unframer {
    buffer: Vec<u8>,
}

impl Unframer {
    pub fn push(&mut self, bytes: &[u8]) {
        self.buffer.extend_from_slice(bytes);
    }

    /// The next whole message, None until more bytes arrive.
    pub fn next(&mut self) -> Result<Option<Message>, Malformed> {
        let Some(length) = self.buffer.first_chunk::<4>() else {
            return Ok(None);
        };
        let length = u32::from_be_bytes(*length) as usize;
        if length > MAX_MESSAGE {
            return Err(Malformed);
        }
        let end = 4 + length;
        if self.buffer.len() < end {
            return Ok(None);
        }
        let message = Message::read(&self.buffer[4..end])?;
        self.buffer.drain(..end);
        Ok(Some(message))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message(payload: Payload) -> Message {
        Message {
            source: "sender-0".into(),
            destination: "receiver-0".into(),
            namespace: "urn:x-cast:test".into(),
            payload,
        }
    }

    #[test]
    fn a_ping_is_what_every_sender_sends() {
        let ping = Message {
            namespace: "urn:x-cast:com.google.cast.tp.heartbeat".into(),
            ..message(Payload::Text("{\"type\":\"PING\"}".into()))
        };
        let mut expected = vec![0, 0, 0, 0x58, 8, 0, 0x12, 8];
        expected.extend_from_slice(b"sender-0\x1a\x0areceiver-0\"'");
        expected.extend_from_slice(b"urn:x-cast:com.google.cast.tp.heartbeat");
        expected.extend_from_slice(b"\x28\x00\x32\x0f{\"type\":\"PING\"}");
        expected[3] = (expected.len() - 4) as u8;
        assert_eq!(ping.frame(), expected);
    }

    #[test]
    fn messages_survive_any_cutting_of_the_stream() {
        let sent = [
            message(Payload::Text("{\"a\":\"é\"}".into())),
            message(Payload::Binary(vec![0, 255, 1])),
            message(Payload::Text(String::new())),
        ];
        let stream: Vec<u8> = sent.iter().flat_map(Message::frame).collect();
        for size in 1..=stream.len() {
            let mut unframer = Unframer::default();
            let mut received = Vec::new();
            for part in stream.chunks(size) {
                unframer.push(part);
                while let Some(message) = unframer.next().unwrap() {
                    received.push(message);
                }
            }
            assert_eq!(received, sent, "in parts of {size}");
        }
    }

    #[test]
    fn a_huge_message_is_refused_before_it_arrives() {
        let mut unframer = Unframer::default();
        unframer.push(&(MAX_MESSAGE as u32 + 1).to_be_bytes());
        assert_eq!(unframer.next(), Err(Malformed));
    }

    #[test]
    fn a_message_missing_a_part_is_refused() {
        let whole = Writer::default()
            .bytes(2, b"s")
            .bytes(3, b"d")
            .bytes(4, b"n")
            .varint(5, 0)
            .bytes(7, b"binary where text was announced")
            .done();
        for body in [&whole[..], &whole[..9], &[], &[0xff]] {
            let mut unframer = Unframer::default();
            unframer.push(&(body.len() as u32).to_be_bytes());
            unframer.push(body);
            assert_eq!(unframer.next(), Err(Malformed), "{body:02x?}");
        }
    }
}
