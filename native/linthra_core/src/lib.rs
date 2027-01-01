//! Linthra's Rust core: the library primitives, and the backend as it moves
//! here from Dart (docs/development/rust-backend.md).
//!
//! The first responsibility of this crate is intentionally narrow: index and
//! search very large music libraries without asking Flutter to walk hundreds of
//! thousands of Dart objects for every query. The public API is platform-neutral
//! so Android/iOS/desktop bindings can be added later without changing the core.

use std::collections::{BTreeMap, HashSet};

pub mod album_merge;
pub mod android_outputs;
pub mod api;
pub mod artwork_cache;
pub mod audio_backend;
pub mod audio_focus;
pub mod audiobookshelf;
pub mod cache_eviction;
#[cfg(test)]
mod cache_eviction_cases_test;
pub mod cast;
pub mod catalog;
pub mod crossfade;
pub mod cue_sheet;
mod dart_num;
mod dart_str;
pub mod diagnostics;
#[cfg(test)]
mod diagnostics_cases_test;
pub mod download_gate;
#[cfg(test)]
mod download_gate_cases_test;
#[cfg(test)]
mod download_held_cases_test;
pub mod download_ledger;
#[cfg(test)]
mod download_ledger_run_test;
#[cfg(test)]
mod download_ledger_test;
pub mod download_records;
pub mod download_resume;
#[cfg(test)]
mod download_settle_cases_test;
pub mod download_state;
pub mod equalizer;
pub mod favorites;
pub mod ffi;
/// flutter_rust_bridge's glue for [api], generated: do not edit.
mod frb_generated;
pub mod hash;
#[cfg(test)]
mod hash_cases_test;
pub mod http;
pub mod jellyfin;
pub mod kept_playlists;
#[cfg(test)]
mod kept_playlists_test;
pub mod library_grouping;
#[cfg(test)]
mod library_grouping_test;
pub mod library_search;
pub mod library_sync;
#[cfg(test)]
mod library_sync_run_test;
#[cfg(test)]
mod library_sync_test;
pub mod local_network;
#[cfg(test)]
mod local_network_cases_test;
pub mod local_reconcile;
mod local_server;
pub mod lrclib;
pub mod lyrics;
#[cfg(test)]
mod lyrics_cases_test;
pub mod media;
pub mod media_browser;
#[cfg(test)]
mod media_browser_cases_test;
pub mod mpris;
mod normalize;
pub mod offline_files;
pub mod optical;
pub mod ordered;
pub mod paging;
#[cfg(target_os = "linux")]
pub mod pipewire;
pub mod play_reports;
#[cfg(test)]
mod playback_policy_cases_test;
pub mod playback_rules;
pub mod playback_session;
#[cfg(test)]
mod playback_session_cases_test;
pub mod player_desk;
#[cfg(test)]
mod player_desk_run_test;
#[cfg(test)]
mod player_desk_test;
#[cfg(test)]
mod playlist_add_cases_test;
pub mod playlist_book;
#[cfg(test)]
mod playlist_book_run_test;
#[cfg(test)]
mod playlist_book_test;
pub mod playlist_status;
#[cfg(test)]
mod playlist_status_cases_test;
pub mod playlists;
pub mod plex;
pub mod queue_edits;
#[cfg(test)]
mod queue_edits_cases_test;
#[cfg(test)]
mod queue_edits_test;
pub mod queue_moves;
#[cfg(test)]
mod queue_moves_cases_test;
pub mod reachability;
pub mod recent_history;
pub mod remote_cache;
#[cfg(test)]
mod remote_cache_trim_cases_test;
pub mod replay_gain;
pub mod scan;
pub mod search_rank;
#[cfg(test)]
mod search_rank_cases_test;
#[cfg(test)]
mod shared_cases_test;
pub mod smart_mixes;
#[cfg(test)]
mod song_origin_cases_test;
pub mod song_origins;
pub mod song_sort;
pub mod sponsor;
#[cfg(test)]
mod sponsor_cases_test;
pub mod store_documents;
#[cfg(test)]
mod store_documents_cases2_test;
#[cfg(test)]
mod store_documents_cases_test;
#[cfg(test)]
mod stream_probe_cases_test;
pub mod stream_quality;
#[cfg(test)]
mod stream_quality_test;
pub mod stream_recovery;
pub mod subsonic;
pub mod sync_pace;
pub mod sync_record;
pub mod tags;
pub mod track_availability;
#[cfg(test)]
mod track_availability_cases_test;
pub mod track_end;
pub mod track_unifier;
#[cfg(test)]
mod track_unifier_cases_test;
#[cfg(test)]
mod track_unifier_property_test;
pub mod transfer_slots;
#[cfg(test)]
mod transfer_slots_test;
pub mod typos;
mod url;
pub mod voice_search;
pub mod webdav;

use normalize::normalized_tokens;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackRecord {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: Option<String>,
    pub provider: String,
}

impl TrackRecord {
    pub fn new(
        id: impl Into<String>,
        title: impl Into<String>,
        artist: impl Into<String>,
        album: impl Into<String>,
        album_artist: Option<String>,
        provider: impl Into<String>,
    ) -> Self {
        Self {
            id: id.into(),
            title: title.into(),
            artist: artist.into(),
            album: album.into(),
            album_artist,
            provider: provider.into(),
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct Posting {
    track_index: usize,
    weight: u16,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SearchHit<'a> {
    pub track: &'a TrackRecord,
    pub score: u32,
}

/// Immutable inverted index designed for fast repeated searches.
///
/// Tokens live in a BTreeMap rather than a HashMap because the ordered keyspace
/// makes prefix lookup (`metal` → `metallica`) logarithmic to enter and linear
/// only in the number of matching tokens. Query work therefore scales with the
/// relevant postings, not the full catalog size.
pub struct LibraryIndex {
    tracks: Vec<TrackRecord>,
    postings: BTreeMap<String, Vec<Posting>>,
}

impl LibraryIndex {
    pub fn build(tracks: Vec<TrackRecord>) -> Self {
        let mut postings: BTreeMap<String, Vec<Posting>> = BTreeMap::new();

        for (track_index, track) in tracks.iter().enumerate() {
            index_field(&mut postings, track_index, &track.title, 12);
            index_field(&mut postings, track_index, &track.artist, 8);
            index_field(&mut postings, track_index, &track.album, 5);
            if let Some(album_artist) = &track.album_artist {
                index_field(&mut postings, track_index, album_artist, 6);
            }
            // Provider is intentionally searchable at a low weight. It makes
            // diagnostics/power-user searches useful without outranking music
            // metadata (e.g. "navidrome halo").
            index_field(&mut postings, track_index, &track.provider, 2);
        }

        Self { tracks, postings }
    }

    pub fn len(&self) -> usize {
        self.tracks.len()
    }

    pub fn is_empty(&self) -> bool {
        self.tracks.is_empty()
    }

    /// Searches using AND semantics across query terms and prefix semantics
    /// within each term. Results are ranked by field importance and exact-token
    /// matches, then deterministically by title/id/provider/index for stable UI
    /// ordering even when providers expose otherwise-identical copies.
    pub fn search(&self, query: &str, limit: usize) -> Vec<SearchHit<'_>> {
        if limit == 0 {
            return Vec::new();
        }
        let mut ranked = self.scored_matches(query);
        if ranked.is_empty() {
            return Vec::new();
        }
        // A total order (the track index breaks the last tie), so selecting
        // the best `limit` and sorting only those gives exactly what sorting
        // everything and truncating would. A broad query ("m" while typing)
        // matches the whole catalog; sorting all of it by title to keep 50
        // was most of that query's time.
        let order = |(left_index, left_score): &(usize, u32),
                     (right_index, right_score): &(usize, u32)| {
            right_score
                .cmp(left_score)
                .then_with(|| {
                    self.tracks[*left_index]
                        .title
                        .cmp(&self.tracks[*right_index].title)
                })
                .then_with(|| {
                    self.tracks[*left_index]
                        .id
                        .cmp(&self.tracks[*right_index].id)
                })
                .then_with(|| {
                    self.tracks[*left_index]
                        .provider
                        .cmp(&self.tracks[*right_index].provider)
                })
                .then_with(|| left_index.cmp(right_index))
        };
        if ranked.len() > limit {
            ranked.select_nth_unstable_by(limit - 1, order);
            ranked.truncate(limit);
        }
        ranked.sort_unstable_by(order);

        ranked
            .into_iter()
            .map(|(track_index, score)| SearchHit {
                track: &self.tracks[track_index],
                score,
            })
            .collect()
    }

    /// The positions (in build order) of every track that matches [query],
    /// unranked and in ascending order. For filtering a list that keeps its
    /// own order, like the Library tabs: it skips ranking entirely, which is
    /// most of the cost of a broad query.
    pub fn matching(&self, query: &str) -> Vec<usize> {
        let mut positions: Vec<usize> = self
            .scored_matches(query)
            .into_iter()
            .map(|(track, _)| track)
            .collect();
        positions.sort_unstable();
        positions
    }

    /// Every track that matches [query] with its score, in no particular
    /// order: the AND of every query term, each scored by the best field and
    /// token it prefix-matches. Empty when anything rules the query out.
    fn scored_matches(&self, query: &str) -> Vec<(usize, u32)> {
        if self.tracks.is_empty() {
            return Vec::new();
        }

        let terms = normalized_tokens(query);
        if terms.is_empty() {
            return Vec::new();
        }

        // Evaluate the rarest query token first. A common token such as
        // "album" can have a posting for every track in a 200k catalog;
        // collecting 200k candidates for that before seeing a selective token
        // such as "199421" wastes both CPU and memory. Counting posting lengths
        // is cheap, then subsequent common terms only keep the candidates that
        // already survived the selective terms.
        //
        // A term that starts no token at all is matched against the tokens a
        // few typos away instead (see typos.rs); only when there are none
        // either does it rule the query out.
        let mut planned_terms: Vec<(String, Option<Vec<&String>>, usize)> = Vec::new();
        for term in terms {
            let estimated_postings = self.estimated_postings(&term);
            if estimated_postings > 0 {
                planned_terms.push((term, None, estimated_postings));
                continue;
            }
            let near = self.tokens_with_typos(&term);
            if near.is_empty() {
                return Vec::new();
            }
            let count = near.iter().map(|token| self.postings[*token].len()).sum();
            planned_terms.push((term, Some(near), count));
        }
        planned_terms.sort_unstable_by_key(|(_, _, count)| *count);

        // Scratch indexed by track rather than hash maps: a broad term ("m")
        // matches the whole catalog, and then hashing every posting was most
        // of the query. A dense lookup is one load, at the cost of clearing
        // three catalog-sized arrays per query.
        let track_count = self.tracks.len();
        // How many terms each track has matched so far. A track is still a
        // candidate for the term in round `r` only if it matched all `r`
        // earlier ones, so elimination needs no separate set.
        let mut matched: Vec<u32> = vec![0; track_count];
        // The best score of the current term per track (several of its
        // fields, or several tokens sharing the prefix, can match).
        let mut best_for_term: Vec<u16> = vec![0; track_count];
        let mut total: Vec<u32> = vec![0; track_count];
        let mut survivors: Vec<usize> = Vec::new();

        for (round, (term, near, _)) in planned_terms.into_iter().enumerate() {
            let round = round as u32;
            let mut next: Vec<usize> = Vec::with_capacity(survivors.len());

            // (token, its postings, the score a posting of it earns)
            // Records one posting of this term: the track's first hit for it
            // if it matched every earlier term, else a better score for it.
            let mut take = |track: usize, score: u16| {
                if matched[track] == round {
                    matched[track] = round + 1;
                    best_for_term[track] = score;
                    next.push(track);
                } else if matched[track] == round + 1 {
                    best_for_term[track] = best_for_term[track].max(score);
                }
                // Otherwise it missed an earlier term and is out.
            };

            match near {
                None => {
                    for (token, token_postings) in self.postings.range(term.clone()..) {
                        if !token.starts_with(&term) {
                            break;
                        }
                        let exact_bonus: u16 = if token == &term { 3 } else { 0 };
                        for posting in token_postings {
                            take(
                                posting.track_index,
                                posting.weight.saturating_add(exact_bonus),
                            );
                        }
                    }
                }
                // A match with typos ranks below any exact one of its field.
                Some(near) => {
                    for token in near {
                        for posting in &self.postings[token] {
                            take(posting.track_index, (posting.weight / 2).max(1));
                        }
                    }
                }
            }

            if next.is_empty() {
                return Vec::new();
            }
            for &track in &next {
                total[track] += u32::from(best_for_term[track]);
            }
            survivors = next;
        }

        survivors
            .into_iter()
            .map(|track| (track, total[track]))
            .collect()
    }

    /// The indexed tokens [term] matches within its typos, for a term that
    /// starts none. Only tokens sharing its first character can, so only that
    /// range of the token map is read.
    fn tokens_with_typos(&self, term: &str) -> Vec<&String> {
        let Some(first) = term.chars().next() else {
            return Vec::new();
        };
        if typos::max_typos(term.chars().count()) == 0 {
            return Vec::new();
        }
        let start = first.to_string();
        self.postings
            .range(start.clone()..)
            .take_while(|(token, _)| token.starts_with(&start))
            .filter(|(token, _)| typos::matches_with_typos(term, token))
            .map(|(token, _)| token)
            .collect()
    }

    fn estimated_postings(&self, term: &str) -> usize {
        let mut count = 0usize;
        for (token, token_postings) in self.postings.range(term.to_owned()..) {
            if !token.starts_with(term) {
                break;
            }
            count = count.saturating_add(token_postings.len());
        }
        count
    }
}

fn index_field(
    postings: &mut BTreeMap<String, Vec<Posting>>,
    track_index: usize,
    value: &str,
    weight: u16,
) {
    // Deduplicate within one field so "Very Very Good" does not artificially
    // outrank another track merely because a token is repeated in its metadata.
    let unique: HashSet<String> = normalized_tokens(value).into_iter().collect();
    for token in unique {
        postings.entry(token).or_default().push(Posting {
            track_index,
            weight,
        });
    }
}

#[cfg(test)]
mod tests {
    use super::{LibraryIndex, SearchHit, TrackRecord};

    fn fixture() -> LibraryIndex {
        LibraryIndex::build(vec![
            TrackRecord::new(
                "1",
                "Master of Puppets",
                "Metallica",
                "Master of Puppets",
                Some("Metallica".into()),
                "navidrome",
            ),
            TrackRecord::new(
                "2",
                "Battery",
                "Metallica",
                "Master of Puppets",
                Some("Metallica".into()),
                "jellyfin",
            ),
            TrackRecord::new(
                "3",
                "Master Blaster",
                "Stevie Wonder",
                "Hotter than July",
                None,
                "local",
            ),
        ])
    }

    #[test]
    fn exact_multi_term_search_prefers_title_and_artist() {
        let index = fixture();
        let hits = index.search("metallica master", 10);
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].track.id, "1");
    }

    #[test]
    fn prefix_search_does_not_scan_for_an_exact_full_word() {
        let index = fixture();
        let hits = index.search("met mast", 10);
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].track.id, "1");
    }

    #[test]
    fn query_terms_have_and_semantics() {
        let index = fixture();
        let hits = index.search("stevie puppets", 10);
        assert!(hits.is_empty());
    }

    #[test]
    fn provider_can_be_used_as_a_low_weight_filter_term() {
        let index = fixture();
        let hits = index.search("jellyfin battery", 10);
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].track.id, "2");
    }

    /// A catalog whose metadata is deliberately awkward: accents, a ligature,
    /// a sharp s, a decomposed name, and two non-Latin scripts.
    fn accented_fixture() -> LibraryIndex {
        LibraryIndex::build(vec![
            TrackRecord::new("a1", "Jóga", "Björk", "Homogenic", None, "local"),
            TrackRecord::new(
                "a2",
                "Ace of Spades",
                "Motörhead",
                "Ace of Spades",
                None,
                "local",
            ),
            TrackRecord::new(
                "a3",
                "Halo",
                "Beyoncé",
                "I Am… Sasha Fierce",
                None,
                "jellyfin",
            ),
            TrackRecord::new(
                "a4",
                "Straße der Ohren",
                "Einstürzende Neubauten",
                "Tabula Rasa",
                None,
                "local",
            ),
            // Written decomposed on purpose (o + U+0308), the way some servers
            // and filesystems hand it over.
            TrackRecord::new(
                "a5",
                "Kickstart My Heart",
                "Mo\u{0308}tley Cru\u{0308}e",
                "Dr. Feelgood",
                None,
                "local",
            ),
            TrackRecord::new("a6", "Группа крови", "Кино", "Группа крови", None, "local"),
        ])
    }

    fn ids<'a>(hits: &'a [SearchHit<'a>]) -> Vec<&'a str> {
        hits.iter().map(|hit| hit.track.id.as_str()).collect()
    }

    // --- #336: accented metadata ------------------------------------------

    #[test]
    fn an_accent_in_the_middle_of_a_name_is_searchable_without_it() {
        // The case a byte-prefix match could never reach: "bjork" is not a
        // prefix of "björk", because the accent comes before the k.
        let index = accented_fixture();
        assert_eq!(ids(&index.search("bjork", 10)), ["a1"]);
        assert_eq!(ids(&index.search("motorhead", 10)), ["a2"]);
    }

    #[test]
    fn typing_the_accent_finds_the_same_track() {
        // Folding both sides is what makes this symmetric: the listener who
        // knows the spelling is not punished for it.
        let index = accented_fixture();
        assert_eq!(index.search("björk", 10), index.search("bjork", 10));
        assert_eq!(
            index.search("beyoncé halo", 10),
            index.search("beyonce halo", 10)
        );
    }

    #[test]
    fn a_sharp_s_is_findable_spelled_out() {
        let index = accented_fixture();
        assert_eq!(ids(&index.search("strasse", 10)), ["a4"]);
        assert_eq!(ids(&index.search("straße", 10)), ["a4"]);
        assert_eq!(ids(&index.search("einsturzende", 10)), ["a4"]);
    }

    #[test]
    fn decomposed_metadata_is_findable_as_one_word() {
        // Before the combining-mark rule this artist indexed as "mo", "tley",
        // "cru" and "e", so the obvious query found nothing.
        let index = accented_fixture();
        assert_eq!(ids(&index.search("motley", 10)), ["a5"]);
        assert_eq!(ids(&index.search("motley crue", 10)), ["a5"]);
        assert_eq!(ids(&index.search("mötley crüe", 10)), ["a5"]);
        assert!(index.search("tley", 10).is_empty());
    }

    #[test]
    fn a_folded_query_still_earns_the_exact_match_bonus() {
        // "bjork" is now the token, not merely a prefix of it, so the artist
        // hit scores as an exact match rather than as a partial one.
        let index = accented_fixture();
        let exact = index.search("bjork", 10);
        let prefix = index.search("bjor", 10);
        assert_eq!(ids(&exact), ["a1"]);
        assert_eq!(ids(&prefix), ["a1"]);
        assert!(exact[0].score > prefix[0].score);
    }

    #[test]
    fn unfolded_scripts_are_still_searchable() {
        let index = accented_fixture();
        assert_eq!(ids(&index.search("кино", 10)), ["a6"]);
        assert_eq!(ids(&index.search("Кино", 10)), ["a6"]);
    }

    #[test]
    fn folding_does_not_merge_two_different_artists() {
        // Folding is not fuzzy matching: it removes accents, it does not make
        // near-misses match.
        let index = accented_fixture();
        assert!(index.search("bjor k", 10).is_empty());
    }

    #[test]
    fn a_word_that_starts_nothing_is_matched_within_its_typos() {
        let index = accented_fixture();
        let typo = index.search("motorhed", 10);
        let exact = index.search("motorhead", 10);
        assert!(!typo.is_empty());
        assert_eq!(ids(&typo), ids(&exact));
    }

    // --- #343: search edge cases -------------------------------------------

    #[test]
    fn a_query_with_no_tokens_returns_nothing() {
        let index = fixture();
        assert!(index.search("", 10).is_empty());
        assert!(index.search("   ", 10).is_empty());
        assert!(index.search("!!! --- ???", 10).is_empty());
        assert!(index.search("\u{0301}", 10).is_empty());
    }

    #[test]
    fn a_zero_limit_returns_nothing_without_doing_the_work() {
        let index = fixture();
        assert!(index.search("metallica", 0).is_empty());
    }

    #[test]
    fn a_limit_larger_than_the_result_set_returns_everything_it_has() {
        let index = fixture();
        let hits = index.search("metallica", usize::MAX);
        assert_eq!(hits.len(), 2);
    }

    /// `matching` is the unranked view of `search`: the same tracks, as
    /// ascending build positions.
    #[test]
    fn matching_finds_exactly_what_search_finds() {
        let tracks: Vec<TrackRecord> = (0..120)
            .map(|i| {
                TrackRecord::new(
                    format!("id-{i}"),
                    ["Echo", "Lake", "Björk Song"][i % 3],
                    if i % 4 == 0 { "Echo Artist" } else { "Other" },
                    "Album",
                    None,
                    ["local", "plex"][i % 2],
                )
            })
            .collect();
        let index = LibraryIndex::build(tracks);
        for query in ["echo", "e", "bjork", "album plex", "lake echo", "", "zzz"] {
            let mut from_search: Vec<usize> = index
                .search(query, usize::MAX)
                .iter()
                .map(|hit| {
                    index
                        .tracks
                        .iter()
                        .position(|track| std::ptr::eq(track, hit.track))
                        .expect("a hit is a track of the index")
                })
                .collect();
            from_search.sort_unstable();
            assert_eq!(index.matching(query), from_search, "query {query:?}");
        }
    }

    #[test]
    fn matching_an_empty_index_finds_nothing() {
        assert!(LibraryIndex::build(Vec::new())
            .matching("anything")
            .is_empty());
    }

    #[test]
    fn a_limit_smaller_than_the_result_set_keeps_the_best_ranked() {
        let index = fixture();
        let all = index.search("metallica", 10);
        let capped = index.search("metallica", 1);
        assert_eq!(capped.len(), 1);
        assert_eq!(capped[0].track.id, all[0].track.id);
    }

    /// Selecting the best `limit` before sorting must give exactly the first
    /// `limit` hits of the full ranking, ties included. The library mixes
    /// fields that score differently and many exact duplicates (same title,
    /// id and provider), so every tie-break level is exercised.
    #[test]
    fn every_limit_returns_a_prefix_of_the_full_ranking() {
        let titles = ["Echo", "Echo Chamber", "Lake", "Echoes"];
        let providers = ["local", "jellyfin", "navidrome"];
        let tracks: Vec<TrackRecord> = (0..240)
            .map(|i| {
                TrackRecord::new(
                    format!("id-{}", i % 7),
                    titles[i % titles.len()],
                    if i % 5 == 0 { "Echo Artist" } else { "Other" },
                    if i % 3 == 0 { "Echo Album" } else { "Album" },
                    None,
                    providers[i % providers.len()],
                )
            })
            .collect();
        let index = LibraryIndex::build(tracks);
        // Which record, not just an equal one: exact duplicates are only told
        // apart by their position in the index, the last tie-break.
        let identity = |hits: &[SearchHit<'_>]| -> Vec<(*const TrackRecord, u32)> {
            hits.iter()
                .map(|hit| (hit.track as *const TrackRecord, hit.score))
                .collect()
        };
        for query in ["echo", "e", "echo album", "album", "other"] {
            let full = index.search(query, usize::MAX);
            assert!(full.len() > 50, "query {query:?} should match broadly");
            for limit in [1, 2, 3, 7, 50, full.len() - 1, full.len()] {
                let capped = index.search(query, limit);
                assert_eq!(
                    identity(&capped),
                    identity(&full[..limit]),
                    "query {query:?}, limit {limit}"
                );
            }
        }
    }

    /// The search spelled out track by track, with no index: every query
    /// term must prefix-match a token of some field (AND); a term scores the
    /// best field it matches, that field's weight plus 3 when a token equals
    /// the term exactly; a track's score is the sum over the query's terms.
    fn reference_scores(tracks: &[TrackRecord], query: &str) -> Vec<(usize, u32)> {
        let terms = crate::normalize::normalized_tokens(query);
        let mut scored = Vec::new();
        if terms.is_empty() {
            return scored;
        }
        'tracks: for (index, track) in tracks.iter().enumerate() {
            let mut fields: Vec<(&str, u32)> = vec![
                (&track.title, 12),
                (&track.artist, 8),
                (&track.album, 5),
                (&track.provider, 2),
            ];
            if let Some(album_artist) = &track.album_artist {
                fields.push((album_artist, 6));
            }
            let mut total = 0u32;
            for term in &terms {
                let best = fields
                    .iter()
                    .filter_map(|(value, weight)| {
                        let tokens = crate::normalize::normalized_tokens(value);
                        if tokens.iter().any(|token| token == term) {
                            Some(weight + 3)
                        } else if tokens.iter().any(|token| token.starts_with(term.as_str())) {
                            Some(*weight)
                        } else {
                            None
                        }
                    })
                    .max();
                match best {
                    Some(score) => total += score,
                    None => continue 'tracks,
                }
            }
            scored.push((index, total));
        }
        scored
    }

    /// The index has to find exactly the tracks the reference finds, with
    /// the same scores, whatever data structure it scores them in.
    #[test]
    fn the_index_scores_exactly_like_the_reference() {
        let titles = ["Echo", "Echo Chamber", "Lake", "Echoes", "Björk's Echo"];
        let tracks: Vec<TrackRecord> = (0..300)
            .map(|i| {
                TrackRecord::new(
                    format!("id-{i}"),
                    titles[i % titles.len()],
                    if i % 5 == 0 {
                        "Echo Artist"
                    } else {
                        "Other Björk"
                    },
                    if i % 3 == 0 {
                        "Echo Album"
                    } else {
                        "Album Lake"
                    },
                    if i % 4 == 0 {
                        Some("Echo".to_owned())
                    } else {
                        None
                    },
                    ["local", "jellyfin", "navidrome"][i % 3],
                )
            })
            .collect();
        let index = LibraryIndex::build(tracks.clone());
        let queries = [
            "echo",
            "e",
            "ech",
            "echo echo",
            "echo album",
            "album echo lake",
            "bjork",
            "BJÖRK echo",
            "lake jellyfin",
            "o",
            "nothing",
            "echo nothing",
        ];
        for query in queries {
            let mut from_index: Vec<(usize, u32)> = index
                .search(query, usize::MAX)
                .iter()
                .map(|hit| {
                    let position = tracks
                        .iter()
                        .zip(index.tracks.iter())
                        .position(|(_, indexed)| std::ptr::eq(indexed, hit.track))
                        .expect("a hit is a track of the index");
                    (position, hit.score)
                })
                .collect();
            from_index.sort_unstable();
            assert_eq!(
                from_index,
                reference_scores(&tracks, query),
                "query {query:?}"
            );
        }
    }

    #[test]
    fn searching_an_empty_index_returns_nothing() {
        let index = LibraryIndex::build(Vec::new());
        assert!(index.is_empty());
        assert_eq!(index.len(), 0);
        assert!(index.search("anything", 10).is_empty());
    }

    #[test]
    fn one_unmatched_term_eliminates_the_whole_query() {
        // AND semantics: a term nothing matches is not silently dropped.
        let index = fixture();
        assert!(!index.search("metallica", 10).is_empty());
        assert!(index.search("metallica zzzzz", 10).is_empty());
        assert!(index.search("zzzzz metallica", 10).is_empty());
    }

    #[test]
    fn a_term_longer_than_any_token_matches_nothing() {
        let index = fixture();
        assert!(index.search("metallicaaaaaaaa", 10).is_empty());
    }

    #[test]
    fn surrounding_and_repeated_whitespace_does_not_change_the_result() {
        let index = fixture();
        let plain = index.search("metallica master", 10);
        assert_eq!(index.search("  metallica   master  ", 10), plain);
        assert_eq!(index.search("\tmetallica\nmaster\r\n", 10), plain);
    }

    #[test]
    fn punctuation_inside_a_query_only_separates_terms() {
        let index = fixture();
        let plain = index.search("metallica master", 10);
        assert_eq!(index.search("metallica, master!", 10), plain);
        assert_eq!(index.search("metallica/master", 10), plain);
    }

    #[test]
    fn repeating_a_term_does_not_reorder_the_results() {
        // The repeat adds the same weight to every candidate, so the ranking
        // has to come out identical even though the scores are larger.
        let index = fixture();
        let once = index.search("master", 10);
        let twice = index.search("master master", 10);
        assert_eq!(ids(&once), ids(&twice));
        assert!(twice[0].score > once[0].score);
    }

    #[test]
    fn a_term_that_is_a_prefix_of_another_term_still_ands() {
        let index = fixture();
        let hits = index.search("mast master", 10);
        assert_eq!(ids(&hits), ids(&index.search("master", 10)));
    }

    #[test]
    fn an_absurdly_long_query_is_handled_without_panicking() {
        let index = fixture();
        let long_term = "a".repeat(100_000);
        assert!(index.search(&long_term, 10).is_empty());
        let many_terms = vec!["master"; 5_000].join(" ");
        assert_eq!(
            ids(&index.search(&many_terms, 10)),
            ids(&index.search("master", 10))
        );
    }

    #[test]
    fn blank_metadata_indexes_and_searches_without_panicking() {
        let index = LibraryIndex::build(vec![
            TrackRecord::new("", "", "", "", None, ""),
            TrackRecord::new("b", "Real Title", "", "", Some(String::new()), "local"),
        ]);
        assert_eq!(index.len(), 2);
        assert!(index.search("", 10).is_empty());
        assert_eq!(ids(&index.search("real", 10)), ["b"]);
    }

    #[test]
    fn emoji_and_symbols_in_metadata_do_not_break_the_index() {
        let index = LibraryIndex::build(vec![TrackRecord::new(
            "e1",
            "🎵 Sunrise 🎵",
            "The ✨ Band",
            "Vol. 1",
            None,
            "local",
        )]);
        assert_eq!(ids(&index.search("sunrise", 10)), ["e1"]);
        assert_eq!(ids(&index.search("band", 10)), ["e1"]);
        assert!(index.search("🎵", 10).is_empty());
    }

    #[test]
    fn identical_title_and_id_records_have_a_total_provider_order() {
        let index = LibraryIndex::build(vec![
            TrackRecord::new(
                "same-id",
                "Same Song",
                "Same Artist",
                "Same Album",
                None,
                "plex",
            ),
            TrackRecord::new(
                "same-id",
                "Same Song",
                "Same Artist",
                "Same Album",
                None,
                "jellyfin",
            ),
        ]);

        let hits = index.search("same song", 10);
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].track.provider, "jellyfin");
        assert_eq!(hits[1].track.provider, "plex");
    }
}
