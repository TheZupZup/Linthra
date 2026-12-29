#!/usr/bin/env bash
# Fills corpus/<target>/ with the test fixtures each target starts from, so a
# fuzz run begins from real files instead of from nothing.
set -euo pipefail
cd "$(dirname "$0")"
fixtures=../../../test/fixtures/tags
seed() {
  local target=$1; shift
  mkdir -p "corpus/$target"
  for f in "$@"; do
    if [ -f "$f" ]; then cp "$f" "corpus/$target/"; fi
  done
}
seed tags_flac "$fixtures"/*.flac
seed tags_ogg "$fixtures"/*.ogg "$fixtures"/*.opus
seed tags_mp3 "$fixtures"/*.mp3
seed tags_mp4 "$fixtures"/*.m4a "$fixtures"/*.mp4
seed tags_wav "$fixtures"/*.wav
seed tags_aiff "$fixtures"/*.aiff "$fixtures"/*.aifc
seed tags_ape "$fixtures"/*.ape
seed tags_matroska "$fixtures"/*.mka "$fixtures"/real_webm.opus
seed tags_wavpack "$fixtures"/*.wv
seed tags_any "$fixtures"/*
seed tags_id3v2 seeds/id3v2/*
seed tags_vorbis_comments seeds/vorbis_comments/*
seed tags_picture seeds/picture/*
seed cue_sheet seeds/cue_sheet/*
seed subsonic_response seeds/subsonic_response/*
seed lyrics seeds/lyrics/*
seed jellyfin_response seeds/jellyfin_response/*
seed plex_response seeds/plex_response/*
seed audiobookshelf_response seeds/audiobookshelf_response/*
seed offline_file_names seeds/offline_file_names/*
seed download_records seeds/download_records/*
seed playback_session seeds/playback_session/*
seed cache_index seeds/cache_index/*
seed catalog_file seeds/catalog_file/*
seed cast_file "$fixtures"/*.mp3 "$fixtures"/*.flac "$fixtures"/*.m4a "$fixtures"/*.ogg \
  "$fixtures"/*.opus "$fixtures"/*.wav
seed cast_device seeds/cast_device/* ../src/cast/roots/*.crt ../src/cast/roots/*.crl
seed webdav_listing ../../../test/fixtures/webdav/*.xml ../src/cast/roots/*.crt
