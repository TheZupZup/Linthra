//! Reading an APK: its zip entries and its signing certificate.

use flate2::read::DeflateDecoder;
use std::io::Read;

/// Nothing in an APK comes near this, so a bigger claim is a broken file.
const MAX_ENTRY: u64 = 512 * 1024 * 1024;

pub struct Apk {
    bytes: Vec<u8>,
    entries: Vec<Entry>,
    directory: usize,
}

struct Entry {
    name: String,
    method: u16,
    packed: usize,
    size: u64,
    header: usize,
}

pub fn slice(bytes: &[u8], at: usize, len: usize) -> Result<&[u8], String> {
    at.checked_add(len)
        .and_then(|end| bytes.get(at..end))
        .ok_or_else(|| format!("the file ends before byte {at} + {len}"))
}

pub fn u16_at(bytes: &[u8], at: usize) -> Result<u16, String> {
    Ok(u16::from_le_bytes(slice(bytes, at, 2)?.try_into().unwrap()))
}

pub fn u32_at(bytes: &[u8], at: usize) -> Result<u32, String> {
    Ok(u32::from_le_bytes(slice(bytes, at, 4)?.try_into().unwrap()))
}

fn u64_at(bytes: &[u8], at: usize) -> Result<u64, String> {
    Ok(u64::from_le_bytes(slice(bytes, at, 8)?.try_into().unwrap()))
}

impl Apk {
    pub fn parse(bytes: Vec<u8>) -> Result<Self, String> {
        let end = bytes
            .windows(4)
            .rposition(|four| four == b"PK\x05\x06")
            .ok_or("not a zip file")?;
        let count = u16_at(&bytes, end + 10)?;
        let directory = u32_at(&bytes, end + 16)? as usize;
        let mut entries = Vec::new();
        let mut at = directory;
        for _ in 0..count {
            if slice(&bytes, at, 4)? != b"PK\x01\x02" {
                return Err("the zip directory is damaged".into());
            }
            let name_len = u16_at(&bytes, at + 28)? as usize;
            let name = slice(&bytes, at + 46, name_len)?;
            entries.push(Entry {
                name: String::from_utf8_lossy(name).into_owned(),
                method: u16_at(&bytes, at + 10)?,
                packed: u32_at(&bytes, at + 20)? as usize,
                size: u32_at(&bytes, at + 24)?.into(),
                header: u32_at(&bytes, at + 42)? as usize,
            });
            at += 46
                + name_len
                + u16_at(&bytes, at + 30)? as usize
                + u16_at(&bytes, at + 32)? as usize;
        }
        Ok(Self {
            bytes,
            entries,
            directory,
        })
    }

    pub fn bytes(&self) -> &[u8] {
        &self.bytes
    }

    pub fn names(&self) -> impl Iterator<Item = &str> {
        self.entries.iter().map(|entry| entry.name.as_str())
    }

    pub fn read(&self, name: &str) -> Result<Vec<u8>, String> {
        let entry = self
            .entries
            .iter()
            .find(|entry| entry.name == name)
            .ok_or_else(|| format!("no {name} in the APK"))?;
        if entry.size > MAX_ENTRY {
            return Err(format!("{name} claims {} bytes", entry.size));
        }
        let at = entry.header;
        let start = at
            + 30
            + u16_at(&self.bytes, at + 26)? as usize
            + u16_at(&self.bytes, at + 28)? as usize;
        let packed = slice(&self.bytes, start, entry.packed)?;
        let content = match entry.method {
            0 => packed.to_vec(),
            8 => {
                let mut out = Vec::new();
                DeflateDecoder::new(packed)
                    .take(entry.size + 1)
                    .read_to_end(&mut out)
                    .map_err(|error| format!("{name}: {error}"))?;
                out
            }
            other => return Err(format!("{name} is packed in an unknown way ({other})")),
        };
        if content.len() as u64 != entry.size {
            return Err(format!("{name} is not the size the APK says"));
        }
        Ok(content)
    }

    /// The certificate each signer put in the APK signing block (v3, else v2).
    ///
    /// This reads the certificate; it doesn't check the signature. Android
    /// does that at install, and `apksigner verify` does it by hand.
    pub fn certificates(&self) -> Result<Vec<Vec<u8>>, String> {
        const V2: u32 = 0x7109_871a;
        const V3: u32 = 0xf053_68c0;
        if self.directory < 24
            || slice(&self.bytes, self.directory - 16, 16)? != b"APK Sig Block 42"
        {
            return Ok(Vec::new());
        }
        let size = u64_at(&self.bytes, self.directory - 24)? as usize;
        let start = (self.directory + 8)
            .checked_sub(size + 8)
            .ok_or("the signing block is damaged")?;
        let mut pairs = slice(&self.bytes, start, size.saturating_sub(24))?;
        let (mut v2, mut v3) = (None, None);
        while !pairs.is_empty() {
            let len = u64_at(pairs, 0)? as usize;
            let pair = slice(pairs, 8, len)?;
            match u32_at(pair, 0)? {
                V2 => v2 = Some(&pair[4..]),
                V3 => v3 = Some(&pair[4..]),
                _ => {}
            }
            pairs = &pairs[8 + len..];
        }
        let Some(block) = v3.or(v2) else {
            return Ok(Vec::new());
        };
        let mut signers = prefixed(block, 0)?;
        let mut found = Vec::new();
        while !signers.is_empty() {
            let signer = prefixed(signers, 0)?;
            let signed = prefixed(signer, 0)?;
            let digests = prefixed(signed, 0)?;
            let certificates = prefixed(signed, 4 + digests.len())?;
            found.push(prefixed(certificates, 0)?.to_vec());
            signers = &signers[4 + signer.len()..];
        }
        Ok(found)
    }
}

fn prefixed(bytes: &[u8], at: usize) -> Result<&[u8], String> {
    slice(bytes, at + 4, u32_at(bytes, at)? as usize)
}
