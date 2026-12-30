//! What a library sync leaves on the device for the next one: whether it was
//! cut off, how far it had come, and what the server said its library was
//! like when it was last read whole. `library_sync` decides what to make of
//! it. Dart keeps the text, one per server.
//!
//! Only fingerprints, counts, times and positions: no address, name or token.

/// Raised when a sync stores something about a song that it didn't before:
/// the next sync then reads everything again, changed or not.
const READS: u32 = 2;

/// How long a whole reading is relied on. A server can change what a song
/// shows without saying so (a cover, say).
const TRUSTED_MS: i64 = 7 * 24 * 60 * 60 * 1000;

/// What a server says its library is like. Two that match mean that nothing
/// changed in between.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Mark {
    /// Navidrome's last scan, the change counters of the Plex libraries
    /// picked, or the time on Jellyfin's clock.
    pub text: String,
    /// The songs it has, when it can also list those changed since `text`.
    pub total: Option<i64>,
}

/// The library as it was last read whole.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Whole {
    pub mark: Mark,
    /// The songs this left in the library.
    pub count: i64,
    pub at_ms: i64,
}

impl Whole {
    pub fn trusted(&self, now_ms: i64) -> bool {
        (0..TRUSTED_MS).contains(&now_ms.saturating_sub(self.at_ms))
    }
}

/// How far a reading that was cut off had come.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Part {
    pub mark: Mark,
    /// Where to go on, as whoever reads this server counts it.
    pub position: String,
    /// The songs read and saved up to there.
    pub count: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Record {
    pub account: String,
    /// A sync began and didn't end.
    pub pending: bool,
    pub whole: Option<Whole>,
    pub part: Option<Part>,
}

impl Record {
    pub fn read(text: &str) -> Record {
        let mut lines = text.lines();
        let Some(header) = lines.next().and_then(|l| l.strip_prefix("sync ")) else {
            // Older versions saved the account of a sync that was cut off,
            // and nothing else.
            return Record {
                account: text.to_owned(),
                pending: true,
                ..Record::default()
            };
        };
        let fields: Vec<(&str, &str)> = lines.filter_map(|l| l.split_once('=')).collect();
        let get = |key: &str| fields.iter().find(|(k, _)| *k == key).map(|(_, v)| *v);
        let number = |key: &str| get(key).and_then(|v| v.parse::<i64>().ok());
        let current = header == READS.to_string();
        let whole = || {
            Some(Whole {
                mark: Mark {
                    text: get("whole")?.to_owned(),
                    total: number("whole-total"),
                },
                count: number("whole-count")?,
                at_ms: number("whole-at")?,
            })
        };
        let part = || {
            Some(Part {
                mark: Mark {
                    text: get("part")?.to_owned(),
                    total: number("part-total"),
                },
                position: get("part-position")?.to_owned(),
                count: number("part-count")?,
            })
        };
        Record {
            account: get("account").unwrap_or_default().to_owned(),
            pending: get("pending").is_some(),
            whole: current.then(whole).flatten(),
            part: current.then(part).flatten(),
        }
    }

    pub fn write(&self) -> String {
        let mut out = format!("sync {READS}");
        let mut put = |key: &str, value: &str| {
            // A server's text can't add a line of its own.
            let value = value.replace(['\n', '\r'], " ");
            out.push_str(&format!("\n{key}={value}"));
        };
        put("account", &self.account);
        if self.pending {
            put("pending", "1");
        }
        if let Some(whole) = &self.whole {
            put("whole", &whole.mark.text);
            if let Some(total) = whole.mark.total {
                put("whole-total", &total.to_string());
            }
            put("whole-count", &whole.count.to_string());
            put("whole-at", &whole.at_ms.to_string());
        }
        if let Some(part) = &self.part {
            put("part", &part.mark.text);
            if let Some(total) = part.mark.total {
                put("part-total", &total.to_string());
            }
            put("part-position", &part.position);
            put("part-count", &part.count.to_string());
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record() -> Record {
        let mark = |text: &str, total| Mark {
            text: text.into(),
            total,
        };
        Record {
            account: "ada".into(),
            pending: true,
            whole: Some(Whole {
                mark: mark("2026-12-28T22:50:09.844Z 1=2", None),
                count: 12,
                at_ms: 99,
            }),
            part: Some(Part {
                mark: mark("t", Some(40)),
                position: "1:200".into(),
                count: 7,
            }),
        }
    }

    #[test]
    fn a_record_reads_back_as_written() {
        let full = record();
        assert_eq!(Record::read(&full.write()), full);
        let bare = Record {
            account: "ada".into(),
            ..Record::default()
        };
        assert_eq!(Record::read(&bare.write()), bare);
    }

    #[test]
    fn a_servers_text_cant_forge_a_field() {
        let mut forged = record();
        forged.whole.as_mut().unwrap().mark.text = "x\nwhole-count=0\naccount=bob".into();
        let read = Record::read(&forged.write());
        assert_eq!(
            (read.account.as_str(), read.whole.unwrap().count),
            ("ada", 12)
        );
    }

    #[test]
    fn an_older_versions_record_is_a_sync_cut_off() {
        let old = Record::read("0f3a");
        assert_eq!((old.account.as_str(), old.pending), ("0f3a", true));
        assert_eq!((old.whole, old.part), (None, None));
    }

    #[test]
    fn a_change_in_what_is_stored_reads_everything_again() {
        let text = record().write().replacen("sync 2", "sync 1", 1);
        let read = Record::read(&text);
        assert_eq!((read.account.as_str(), read.pending), ("ada", true));
        assert_eq!((read.whole, read.part), (None, None));
    }

    #[test]
    fn a_whole_reading_is_trusted_for_a_week() {
        let whole = record().whole.unwrap();
        assert!(whole.trusted(99) && whole.trusted(99 + TRUSTED_MS - 1));
        // Too old, or a clock that was set back.
        assert!(!whole.trusted(99 + TRUSTED_MS) && !whole.trusted(98));
    }
}
