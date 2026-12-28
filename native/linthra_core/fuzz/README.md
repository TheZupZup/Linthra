# Fuzzing the file parsers

The tag readers (`src/tags/`) and the CUE sheet parser (`src/cue_sheet.rs`)
read files from NAS shares, USB drives and bad rips, and the Subsonic reader
(`src/subsonic/`) reads whatever a server, or a proxy in front of it, sends.
These targets throw
mutated files at them and look for panics. A panic doesn't crash the app (the
C ABI catches it, see `guard` in `src/ffi.rs`), but the file then reads as
unreadable, so every one found is a bug to fix, with a regression test.

| Target | Reads |
| --- | --- |
| `tags_flac`, `tags_ogg`, `tags_mp3`, `tags_mp4`, `tags_wav`, `tags_aiff`, `tags_ape`, `tags_matroska`, `tags_wavpack` | one format's reader, from the start of the file |
| `tags_any` | `tags::read`, which picks the reader by the file's magic |
| `tags_id3v2` | an ID3v2 body (first two bytes: version, flags) |
| `tags_vorbis_comments` | a Vorbis comment block |
| `tags_picture` | a FLAC picture block |
| `audiobookshelf_response` | an Audiobookshelf server's answer, read as every kind of answer, and as a library id a URL is built from |
| `cache_index` | a fetched body as the artwork cache sniffs it, and the remote cache's saved index: read, never a key carrying a credential |
| `cast_device` | a Cast device's certificate, proof and list of revoked devices before it is trusted, and the messages of a trusted one |
| `cast_file` | a music file whose tags are blanked on its way to a Cast device, whole and in pieces |
| `catalog_file` | a music catalog file as a disk can leave it, opened (and migrated) and read |
| `cue_sheet` | a sheet's bytes, decoded and parsed |
| `download_records` | a saved download records document, read record by record |
| `playback_session` | a saved playback session record, read with every answer to "can this play now", and the same text as a track uri and a cover reference |
| `jellyfin_response` | a Jellyfin server's answer, read as every kind of answer, and as a control socket message and a version |
| `plex_response` | a Plex server's or plex.tv's answer, read as every kind of answer and as a lyric stream, and as text the URLs and the token redaction are built from |
| `offline_file_names` | a track id and an extension, named as an offline file: the name must never leave the folder |
| `lyrics` | lyrics text, as `.lrc` and as plain text: every line a slice of the input |
| `subsonic_response` | a server's answer: the envelope, then every list read out of it |
| `webdav_listing` | a WebDAV server's folder listing, which must never lead out of the folder asked for, and the certificate it shows |

## Running

cargo-fuzz needs nightly. `rust-toolchain.toml` here pins the date, so from
this folder cargo picks it up on its own:

```bash
cargo install cargo-fuzz --version 0.13.2 --locked
```

From `native/linthra_core/fuzz/`, seed the corpora from the test fixtures,
then run a target for a while:

```bash
./seed.sh
cargo fuzz run -O tags_mp4 -- -max_total_time=300 -max_len=65536
```

A panic leaves the input under `artifacts/<target>/`. Replay it with
`cargo fuzz run -O <target> <file>`, turn it into a test next to the
reader it broke, and fix the reader. `corpus/` and `artifacts/` are not
committed; `seeds/` holds the inputs `seed.sh` can't take from
`test/fixtures/`.

## In CI

`.github/workflows/rust-fuzz.yml` runs every target for 10 minutes each
Sunday, and for a minute on a pull request that touches the parsers or the
targets. A panic fails the run and keeps the input as an artifact
(`fuzz-crash-<target>`). Moving the nightly pin is a change of its own:
bump the date in `rust-toolchain.toml` and let the pull request's short run
check it builds.
