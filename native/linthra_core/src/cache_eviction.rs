//! Which cached tracks to delete so a new download fits under the cache limit.
//!
//! Asked by the download ledger (`download_ledger`), and held to the cases in
//! `test/fixtures/cache_eviction_cases.json`. Pure: it takes the cache's
//! metadata and returns a plan, with no I/O.
//!
//! Rules, in order:
//!  - Entries Linthra does not manage (on-device tracks) and zero-byte entries
//!    are never evicted. An unmanaged entry's size still counts as used.
//!  - Protected tracks (the one playing, the ones about to play) are never
//!    evicted, nor are pinned ("Keep offline") ones.
//!  - With `only_preloaded`, only automatic pre-caches are candidates, so a
//!    pre-cache never removes a track the user downloaded.
//!  - Automatic pre-caches go before user downloads. Within each kind the least
//!    recently used goes first: never played counts as oldest, then the oldest
//!    download, then the track id in UTF-16 order, the way Dart compares
//!    strings.
//!  - A re-download replaces its own copy: that copy neither counts as used
//!    nor can be evicted.
//!  - When even evicting every candidate would not make room, nothing is
//!    evicted and the plan says it does not fit.

use std::cmp::Ordering;
use std::collections::HashSet;

/// What the policy needs to know about one cached track. Times are opaque
/// instants in one unit (the caller picks it); `None` means never.
#[derive(Clone, Debug)]
pub struct CachedEntry<'a> {
    /// Its cache key: source and id joined by NUL, as UTF-16 code units.
    /// Two providers can use the same id for different songs, so keys are
    /// compared whole.
    pub key: &'a [u16],
    /// Whether Linthra owns the file, so deleting it frees app-managed space.
    pub managed: bool,
    pub size_bytes: i64,
    pub last_accessed: Option<i64>,
    pub cached_at: Option<i64>,
    pub pinned: bool,
    pub preloaded: bool,
    /// The copy the incoming download is written over.
    pub replaced: bool,
}

/// The tracks a download asks the policy to keep, and what it is downloading.
#[derive(Clone, Debug, Default)]
pub struct EvictionRequest<'a> {
    pub incoming_bytes: i64,
    pub max_bytes: i64,
    /// Never evicted: the track playing and the ones about to play.
    pub protected: HashSet<&'a [u16]>,
    /// Only automatic pre-caches may go.
    pub only_preloaded: bool,
}

/// The policy's answer: indices into the cached entries, in the order to
/// delete them, and whether the download fits once they are gone.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EvictionPlan {
    pub evict: Vec<usize>,
    pub fits: bool,
}

impl EvictionPlan {
    const FITS: Self = Self {
        evict: Vec::new(),
        fits: true,
    };
    const DOES_NOT_FIT: Self = Self {
        evict: Vec::new(),
        fits: false,
    };
}

/// Whether `entry` may be removed to make room, by the rules [plan] applies.
pub fn is_evictable(
    entry: &CachedEntry,
    protected: &HashSet<&[u16]>,
    only_preloaded: bool,
) -> bool {
    entry.managed
        && entry.size_bytes > 0
        && !entry.pinned
        && (!only_preloaded || entry.preloaded)
        && !protected.contains(entry.key)
}

/// Plans which of `cached` to delete so `request` fits.
pub fn plan(cached: &[CachedEntry], request: &EvictionRequest) -> EvictionPlan {
    let mut used: i64 = 0;
    let mut candidates: Vec<usize> = Vec::new();
    for (index, entry) in cached.iter().enumerate() {
        if entry.replaced {
            continue;
        }
        used += entry.size_bytes;
        if is_evictable(entry, &request.protected, request.only_preloaded) {
            candidates.push(index);
        }
    }

    let fits_after = |freed: i64| used - freed + request.incoming_bytes <= request.max_bytes;
    if fits_after(0) {
        return EvictionPlan::FITS;
    }
    // Larger than the whole limit: it can never fit, so nothing is deleted.
    if request.incoming_bytes > request.max_bytes {
        return EvictionPlan::DOES_NOT_FIT;
    }

    let (evict, freed) = in_order(cached, candidates, fits_after);
    if fits_after(freed) {
        EvictionPlan { evict, fits: true }
    } else {
        EvictionPlan::DOES_NOT_FIT
    }
}

/// The first of `candidates` to go until `enough` says what they free is, and
/// the bytes that is: all of them when it never does.
fn in_order(
    cached: &[CachedEntry],
    mut candidates: Vec<usize>,
    enough: impl Fn(i64) -> bool,
) -> (Vec<usize>, i64) {
    candidates.sort_by(|&a, &b| evict_first(&cached[a], &cached[b]));
    let mut evict = Vec::new();
    let mut freed: i64 = 0;
    for index in candidates {
        if enough(freed) {
            break;
        }
        evict.push(index);
        freed = freed.saturating_add(cached[index].size_bytes);
    }
    (evict, freed)
}

/// The pre-caches to delete to free `bytes`, in order, and what they free:
/// less than asked when there aren't enough of them.
pub fn free_pre_caches(
    cached: &[CachedEntry],
    bytes: i64,
    protected: &HashSet<&[u16]>,
) -> (Vec<usize>, i64) {
    let candidates = (0..cached.len())
        .filter(|&i| is_evictable(&cached[i], protected, true))
        .collect();
    in_order(cached, candidates, |freed| freed >= bytes)
}

/// Eviction order: pre-caches first, then least recently used, then oldest
/// download, then track id.
fn evict_first(a: &CachedEntry, b: &CachedEntry) -> Ordering {
    b.preloaded
        .cmp(&a.preloaded)
        .then_with(|| oldest_first(a.last_accessed, b.last_accessed))
        .then_with(|| oldest_first(a.cached_at, b.cached_at))
        .then_with(|| id_of(a.key).cmp(id_of(b.key)))
}

/// The track id in a cache key.
fn id_of(key: &[u16]) -> &[u16] {
    match key.iter().position(|&unit| unit == 0) {
        Some(nul) => &key[nul + 1..],
        None => key,
    }
}

/// `None` (never) sorts before any real time.
fn oldest_first(a: Option<i64>, b: Option<i64>) -> Ordering {
    // Option's own order already puts None first.
    a.cmp(&b)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(source: &str, id: &str) -> Vec<u16> {
        format!("{source}\0{id}").encode_utf16().collect()
    }

    fn entry(key: &[u16], size: i64, accessed: Option<i64>) -> CachedEntry<'_> {
        CachedEntry {
            key,
            managed: true,
            size_bytes: size,
            last_accessed: accessed,
            cached_at: None,
            pinned: false,
            preloaded: false,
            replaced: false,
        }
    }

    #[test]
    fn evicts_the_least_recently_used_until_it_fits() {
        let keys = ["new", "old", "mid"].map(|id| key("jellyfin", id));
        let cached = [
            entry(&keys[0], 100, Some(30)),
            entry(&keys[1], 100, Some(10)),
            entry(&keys[2], 100, Some(20)),
        ];
        let request = EvictionRequest {
            incoming_bytes: 150,
            max_bytes: 300,
            ..EvictionRequest::default()
        };
        assert_eq!(
            plan(&cached, &request),
            EvictionPlan {
                evict: vec![1, 2],
                fits: true
            }
        );
    }

    #[test]
    fn ids_compare_by_utf16_code_units_whatever_their_source() {
        // U+FF5E is one UTF-16 unit; U+1F600 is a surrogate pair starting
        // 0xD83D. UTF-16 puts the emoji first, UTF-8 the other way round.
        let (a, b) = (key("jellyfin", "\u{FF5E}"), key("plex", "\u{1F600}"));
        assert_eq!(
            evict_first(&entry(&b, 10, None), &entry(&a, 10, None)),
            Ordering::Less
        );
    }
}
