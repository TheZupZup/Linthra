# linthra_core (Rust)

`linthra_core` is the Rust core that holds Linthra's decision logic. It searches very large catalogs without making Flutter walk 100,000–200,000 track objects for every keystroke, groups the catalog into albums and artists, and decides which cached tracks to delete when a download needs room.

## Current scope

- an async API for Dart through flutter_rust_bridge (`src/api/`, bindings generated into `lib/core/native/`): the path the backend takes as it moves here (`docs/development/rust-backend.md`)
- immutable inverted index
- title / artist / album / album-artist / provider tokens
- accent-folded, case-folded tokens, so `bjork` finds `Björk`
- prefix search with AND semantics across query terms
- deterministic ranking
- synthetic 200,000-track regression benchmark
- cache eviction policy (`src/cache_eviction.rs`): which cached tracks to delete so a download fits, held to `test/fixtures/cache_eviction_cases.json`
- album and artist grouping (`src/library_grouping.rs`): the Library's albums and artists, their order, and their ids, the same ones the app has always saved. Dart lower-cases the names before they cross, because its case table is not Rust's.
- download rules (`src/download_gate.rs`, `src/download_state.rs`): whether the network lets a download run, how a cancelled download settles its row, and whether a held download is retried or dropped, each held to `test/fixtures/download_*_cases.txt`
- the offline downloads' ledger (`src/download_ledger.rs`): every offline copy and row, the downloads and pre-caches running, what is held for the network, and what may be evicted for each. `CacheDownloadRepository` keeps the waiting (the store, the files, the network) and asks it before and after each wait. `src/download_ledger_run_test.rs` plays random runs with every wait ending in random order
- the playlists (`src/playlist_book.rs`): every playlist with its songs and where it stands with its server, the pushes, creates, deletes and refreshes out, and what an edit, an answer or a sign-out does to them. `SyncedPlaylistRepository` keeps the waiting (its turn, the store, the servers). `src/playlist_book_run_test.rs` plays random runs over two servers; `PLAYLIST_RUNS=300000 cargo test --release playlist_book_run` widens them
- search results order (`src/search_rank.rs`): artists, albums and songs ranked in one list for the Library search's All view, by how each one's own name matches the query (word for word, whole words, starts of words, typos, or another field), then artist, album, song (`test/fixtures/search_rank_cases.txt`)
- playback queue (`src/queue_moves.rs`, `src/queue_edits.rs`): next/previous/jumps, play next, add to queue, remove, reorder, remove-where, shuffle and unshuffle, on entry ids. The shuffle is splitmix64-driven Fisher-Yates, seeded by Dart, so a seed always gives the same order (`test/fixtures/queue_*_cases.txt`)
- audio tags (`src/tags/`): FLAC, Ogg Vorbis, Opus, MP3 (ID3v2, ID3v1, APE), MP4, WAV, AIFF and Monkey's Audio, read by their specs for the local library, with a stress test that damaged files never panic (`test/fixtures/tags/`)
- playback rules (`src/playback_rules.rs`): what an engine error means (locations redacted first, by hand-written scanners that follow Dart's regular expressions), the failure and cause it records, whether to retry, move on or stop after a failure, and what an audio focus change asks for (`test/fixtures/playback_error_cases.txt`)
- the player's desk (`src/player_desk.rs`): which load owns playback, which song the engine really holds, whether a source ended or was lost, reconnects, retries and automatic skips, and what a call, a cast or a sleep does meanwhile. `JustAudioPlaybackController` keeps the engine, the waits, the timers and the words, and carries out the steps it gets back. `src/player_desk_run_test.rs` plays random runs over a pretend Android engine and a pretend libmpv; `PLAYER_RUNS=500000 cargo test --release player_desk_run` widens them, and `PLAYER_SEED=n` prints one
- audio focus machine (`src/audio_focus.rs`): what a call, a voice prompt, a navigation cue, unplugged headphones or the listener's own transport does to playback, as a pure step from (state, event, context) to the next state and the commands the player carries out
- stream recovery (`src/stream_recovery.rs`): the quick reconnect budget and its refill after healthy playback, whether a source that went away ended or was lost (a Linux stream that libmpv gives up on reports its end well short of its length, #905), and when the buffering watchdog arms and fails.
- server reachability (`src/reachability.rs`): how long playback remembers a server it couldn't reach, which of several overlapping attempts gets the last word, what an attempt records, and whether a quick failure is retried once
- local folder availability (`src/scan/availability.rs`): what a failed listing's errno means, what a probe answer does to a selected folder (an empty mount point stays away, a folder that answers again is back), which folders a new selection adds, and whether the return-trip poll runs
- row availability (`src/track_availability.rs`): what a server track's row says (downloaded, cached, offline copy, checking, unreachable, session rejected) from its saved copy and its server's state, held to `test/fixtures/track_availability_cases.txt`
- the local scan's folder walk (`src/scan/walk.rs`, reached through `src/api/scan.rs` and flutter_rust_bridge): every file under a music folder, skipping and reporting unreadable subfolders, failing when the folder itself is gone, refused or stops answering. `test/core/sources/local/native_audio_file_scanner_test.dart` checks it on real folders, and the scan's fault tests in `test/features/library/` stage a pulled drive, a dead share and a move mid-walk around it
- what the scan reads about each listed file (`src/scan/files.rs`): its size and mtime, all of them in one call, whether a file it could not read is really gone, and the bytes of each CUE sheet, each bounded by a stall limit. `test/core/sources/local/native_file_reads_test.dart` checks them on real folders
- the incremental scan's decisions (`src/scan/incremental.rs`): whether the rows already indexed for a file (or for the tracks CUE sheets cut from it) are reused without reading it, by its stamp, its sheets' and whether its cover is still cached, and once it was read, which row it gets and whether its stamp is kept, so a read that says nothing new never throws away a row that was right. `LocalMusicSource._scanFiles` asks both for every file
- naming a scanned file (`src/scan/mapper.rs`): tags first, then the title and a leading track number from the file name (the same expression as Dart's, `\s` and line terminators included) and the artist and album from the folders below the selected one, for files, Android documents and CUE tracks, as `LocalTrackMapper` does. `test/fixtures/local_track_cases.txt` holds the names the Dart mapper gave before it was removed
- audio CDs (`src/optical.rs`): the table of contents (in order, or refused when it contradicts itself), the playable tracks, the MusicBrainz disc id (SHA-1 and base64 written out, to keep the crate dependency-free) and the CD-Text titles and performers, refused whenever the disc can't be trusted. `test/core/services/optical/` holds the fixture discs, and `optical_random_input_test.dart` throws random ones at it
- audio CD drives (`src/optical/`, Linux only): reading a disc's table of contents and playing its tracks. The tests use drives that only exist in memory. See docs/linux/optical-media.md
- CUE sheets (`src/cue_sheet.rs`): decoding a sheet (UTF-8, or the Windows-1251 older Cyrillic rippers write) and reading its FILE, TRACK, INDEX 01, TITLE and PERFORMER lines, as the Dart regular expressions did. Joining each FILE to the sheet's folder and ending each track stay in Dart. `test/fixtures/cue_sheet_cases.json` holds what the Dart reader gave before it was removed
- the selected folders and the merge across them (`src/scan/roots.rs`, `src/scan/merge.rs`): which folders a scan walks and which owns a track, filesystem paths and SAF trees alike, and how the folders' scans become one catalog without losing the music of a folder, or a part of one, that didn't answer. `test/fixtures/local_roots_cases.txt` and `local_scan_merge_cases.txt` hold what the Dart rules answered.
- local file moves (`src/local_reconcile.rs`): after a scan, which files that left a folder the scan read turned up at a new path, matched on a tag identity (a decoded duration, title, artists, album, track number and album id), and which are gone. Dart keeps the uri sets and sends only those files across. `test/fixtures/local_reconcile_cases.txt` holds what the Dart rules gave before they were removed
- cross-server merging (`src/track_unifier.rs`): one library row per song found on several servers, by a conservative score (title, album and artist overlap, a two-second length veto, conflicting track numbers), with text read by the search tokenizer so songs tagged in any script merge (#877). `test/benchmarks/track_unifier_bench.dart` measures it (200 000 copies: ~0.5 s, against ~2.4 s for the Dart rules it replaced)
- now playing (`is_current_playback` in `src/track_unifier.rs`): whether a row is the playing track, by uri or as the same song from another server, with the same match the merge uses
- the Songs list's order (`src/song_sort.rs`): title, artist, album and date added, each way, with its A–Z sections and the album every song is filed under. Every distinct string is ranked once, so the sort compares integers. `test/benchmarks/song_sort_bench.dart` measures it (200 000 songs by artist: ~310 ms, against ~750 ms for the Dart rules it replaced)
- Subsonic answers (`src/subsonic/`, reached through `src/api/subsonic.rs` and flutter_rust_bridge): the `subsonic-response` envelope and the artists, albums, songs, playlists, favourites, OpenSubsonic extensions, lyrics and folders read out of it, by a JSON reader that reads as Dart's `jsonDecode` did (repeated keys, numbers as strings, a single entry for a list of one, a byte order mark, bytes that aren't UTF-8). `test/fixtures/subsonic_response_cases.txt` holds what the Dart client answered for generated and broken answers before it was removed, and the `subsonic_response` fuzz target throws mutated ones at it
- HTTP for the server clients (`src/http/`): `ureq` over rustls (ring), each certificate checked by `rustls-platform-verifier` against the platform's trust store, never a bundled list. `tests/tls_*.rs` serve HTTPS from a local `openssl s_server` and check a private CA the system trusts is reached while an unknown CA or another name is refused. On Android the verifier's Kotlin half is built in the app and initialized by `LinthraApplication` (`src/http/android.rs` is its JNI entry). On Linux and Android, Navidrome/Subsonic, Jellyfin, Plex (server and plex.tv) and Audiobookshelf requests go out through it, via `src/api/http.rs` and `RustHttpClient` (a `package:http` client that streams the body and stops the read when Dart cancels), and so do the offline downloads, which have no overall time or size limit, and the covers the artwork caches fetch

## How Flutter uses it

The crate is built into the app by a Dart build hook, with no download and no prebuilt binary:

- `hook/build.dart` (repo root) runs `cargo build --release --locked` for the target being built and bundles `liblinthra_core.so` as a code asset. Cargo fetches the crates `Cargo.lock` pins when they aren't cached, and the hook remaps cargo's home to `/cargo` in the library so builds from different machines match. `flutter run`, `flutter build` and `flutter test` all run it.
- `src/ffi.rs` is the C ABI, with the grouping call in `src/ffi/library_grouping.rs` the queue in `src/ffi/queue.rs` the end-of-track rule in `src/ffi/track_end.rs`, the incremental scan in `src/ffi/scan_plan.rs`, the search order in `src/ffi/search_rank.rs`, tag reading in `src/ffi/tags.rs` the playback rules in `src/ffi/playback_rules.rs` the audio focus machine in `src/ffi/audio_focus.rs` stream recovery in `src/ffi/stream_recovery.rs` cross-server merging in `src/ffi/track_unifier.rs` local file moves in `src/ffi/local_reconcile.rs` CUE sheets in `src/ffi/cue_sheet.rs` row availability in `src/ffi/track_availability.rs` audio CDs in `src/ffi/optical.rs` and the Songs order in `src/ffi/song_sort.rs`. `lib/core/native/linthra_core_ffi.dart` declares the same functions with `@Native`. Change them together and bump `ABI_VERSION` in `ffi.rs` and `LinthraCore.abiVersion` in `lib/core/native/linthra_core.dart`.
- `lib/core/native/linthra_core.dart` is what the rest of the app uses: `LinthraCore.ensureAvailable` and `NativeSearchIndex`. `groupAlbums` / `groupArtists` / `groupLibrary` call `lib/core/native/native_library_grouping.dart`, and `PlaybackQueue` calls `lib/core/native/native_queue.dart`.

The Rust core is **required**: the rules above run only here, with no Dart copy. When `cargo`/`rustc` are missing, a Linux build has no `cc` to link with, or the Rust standard library for the target isn't installed, the hook fails the build and says what to install. The app checks the library at startup (`LinthraCore.ensureAvailable`).

| Target | What the hook needs |
| --- | --- |
| Linux (x64, arm64) | `cargo`, `rustc` and a C linker (`cc`) |
| Android | the same, plus `rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android`; the hook links with the NDK's clang |

`cargo` is found on `PATH`, then in `$CARGO_HOME/bin` and `~/.cargo/bin`. The hooks runner doesn't pass `RUSTUP_HOME` or `CARGO_HOME` to the hook, so `hook/rust_homes.dart` works them out from disk: a rustup installed with both in one directory (the Flatpak's `/var/lib/rustup`), and the vendored crates' `cargo/config.toml` the Flatpak unpacks next to the app. The F-Droid recipe still sets the old `require_rust` hook user-define; the hook ignores it, since it now requires the core everywhere.

A panic never reaches Dart. Every entry point that computes something runs its rule through `fail_safe` (`src/ffi.rs`), which answers a panic with a plain answer for the same call that can't panic and loses nothing (the files kept, the queue unchanged, nothing merged, playback stopped rather than guessed), and every C entry point runs through `guard` as the last resort. A tag reader that panics on a file reports it as unreadable (`TAGS_PANICKED`). The release profile unwinds for this. `fuzz/` holds cargo-fuzz targets for the tag readers and the CUE parser; see [fuzz/README.md](fuzz/README.md).

The Flatpak builds it with the Rust in `.rust-version` (a generated rustup module) and gets the crates from pinned archives instead of crates.io (`flatpak/foreign.json`, `flatpak/generated/sources/cargo.json`); after a `Cargo.lock` change, run `./scripts/regenerate_flatpak_sources.sh`.

The Android builds (GitHub, Google Play, Sponsor, and the CI debug APK) install the Rust pinned in `.rust-version` with the Android targets (`.github/actions/setup-rust-android`), and `scripts/check_apk_rust_core.py` fails a build whose APK lacks the library for an ABI.

Not covered yet: F-Droid. Its recipe lives in fdroiddata and has to install the same `.rust-version` before the first release built this way, or its build stops matching the signed APK it is checked against. The change is in [docs/distribution/f-droid/rust.md](../../docs/distribution/f-droid/rust.md).

## Run it

```bash
cargo test --manifest-path native/linthra_core/Cargo.toml
cargo run --release --manifest-path native/linthra_core/Cargo.toml --bin benchmark_200k
```

The benchmark uses a generous 50 ms average-query regression ceiling so shared CI runners stay reliable. It is a guard against accidentally turning search into an O(full catalog) operation, not a claim that every device will have identical timings.

## Normalization

Metadata and queries go through the same tokenizer (`src/normalize.rs`), because a fold applied when building the index and not when searching it is worse than no fold at all. It splits on anything that is not alphanumeric, lower-cases, and folds accents.

**What folds.** Latin-1 Supplement and Latin Extended-A, plus the Combining Diacritical Marks block (U+0300–U+036F). That is where Western, Central and Northern European music metadata lives: `Björk`, `Motörhead`, `Beyoncé`, `Dvořák`, `Straße` (→ `strasse`), `Encyclopædia` (→ `encyclopaedia`).

Both spellings of the same text fold to the same token, whether the accent arrived precomposed (`ö`) or decomposed (`o` + U+0308). The decomposed form used to be split *on* the mark, so `Mötley` written that way became the two tokens `mo` and `tley` - the word came apart rather than merely losing its accent.

**What does not fold.** Greek, Cyrillic, Hebrew, Arabic, CJK and Hangul are indexed and searched unchanged. These are not scripts where a listener types the "unaccented" spelling of a name, so folding them would invent a behaviour nobody asked for. Vietnamese folds only as far as its precomposed characters reach into Latin Extended-A; its decomposed form folds fully through the combining-mark rule.

This is also why the fold is hand-written rather than a Unicode normalization crate: one would buy correctness for the scripts the fold deliberately leaves alone, and change what both sides fold.

Folding is **not** fuzzy matching. It removes accents; it does not make near-misses match.

## Typos

A query word that starts no token anywhere in the catalog is matched instead against tokens a few typos away (`src/typos.rs`), so `motorhed`, `bjrok` and `metalica` find Motörhead, Björk and Metallica. A word that starts some token is never matched this way, so every search that found something before finds exactly the same tracks.

- Under 4 characters: no typo. 4 to 6: one. 7 and more: two.
- The first character must match.
- A typo is one character inserted, deleted or replaced, or two neighbours swapped.
- The word may be a mistyped start of the token (`metalic` while typing `metallica`).
- A match with typos scores half its field's weight, below any exact match of the same field.

## Good contribution areas

Rust contributors can work here without knowing Flutter. Useful next steps include compact index serialization, incremental index updates, per-album and per-artist track lookups, memory benchmarks, and the eventual stable Dart/Flutter FFI boundary.
