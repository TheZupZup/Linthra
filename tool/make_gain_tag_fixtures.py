"""Writes the gain_* fixtures in test/fixtures/tags/, which gain_cases.txt
there describes: ReplayGain tags in each place taggers put them.

ffmpeg encodes a tenth of a second of silence, and mutagen writes the tags the
way Picard, foobar2000, mp3gain and opusgain do. Run it from the repository
root after changing a case (it needs ffmpeg and python3-mutagen), then check
the diff of gain_cases.txt against what the Rust test reads:

    python3 tool/make_gain_tag_fixtures.py
"""

from __future__ import annotations

import subprocess
from pathlib import Path

from mutagen.apev2 import APEv2
from mutagen.flac import FLAC
from mutagen.id3 import ID3, TIT2, TXXX
from mutagen.mp4 import MP4, MP4FreeForm
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE

HERE = Path(__file__).resolve().parent.parent / "test" / "fixtures" / "tags"

GAIN = {
    "REPLAYGAIN_TRACK_GAIN": "-7.03 dB",
    "REPLAYGAIN_TRACK_PEAK": "0.988553",
    "REPLAYGAIN_ALBUM_GAIN": "-6.50 dB",
    "REPLAYGAIN_ALBUM_PEAK": "1.021",
}


def encode(name: str, *codec: str, rate: int = 44100) -> Path:
    path = HERE / name
    source = f"anullsrc=r={rate}:cl=mono"
    subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
        + ["-t", "0.1", "-f", "lavfi", "-i", source]
        + ["-map_metadata", "-1", "-bitexact", *codec, str(path)],
        check=True,
    )
    return path


def id3(path: Path, version: int, names: dict[str, str]) -> None:
    tag = ID3()
    tag.add(TIT2(encoding=3, text="Gain"))
    for name, value in names.items():
        # UTF-16, as foobar2000 writes them.
        tag.add(TXXX(encoding=1, desc=name, text=value))
    if version == 3:
        tag.update_to_v23()
    tag.save(path, v1=0, v2_version=version)


def main() -> None:
    mp3 = ["-c:a", "libmp3lame", "-b:a", "32k", "-id3v2_version", "0"]
    lower = {name.lower(): value for name, value in GAIN.items()}

    flac = FLAC(encode("gain_flac.flac", "-c:a", "flac"))
    flac.update({**GAIN, "TITLE": "Gain"})
    flac.save()

    vorbis = OggVorbis(encode("gain_vorbis.ogg", "-c:a", "libvorbis"))
    vorbis.update(lower)
    vorbis.save()

    # Opus says it in 256ths of a dB from R128's reference, 5 dB lower.
    opus = OggOpus(encode("gain_opus.opus", "-c:a", "libopus", rate=48000))
    opus.update({"R128_TRACK_GAIN": "-3072", "R128_ALBUM_GAIN": "-2944"})
    opus.save()

    id3(encode("gain_id3v23.mp3", *mp3), 3, GAIN)
    id3(encode("gain_id3v24.mp3", *mp3), 4, lower)

    # mp3gain writes an APE tag and leaves the ID3 one alone.
    ape = APEv2()
    ape.update({**GAIN, "MP3GAIN_MINMAX": "100,200"})
    ape.save(encode("gain_mp3gain.mp3", *mp3))

    ape = APEv2()
    ape.update(lower)
    ape.save(encode("gain_wavpack.wv", "-c:a", "wavpack", rate=8000))

    mp4 = MP4(encode("gain_aac.m4a", "-c:a", "aac", "-b:a", "32k"))
    for name, value in lower.items():
        mp4[f"----:com.apple.iTunes:{name}"] = MP4FreeForm(value.encode())
    mp4.save()

    path = encode("gain_wav.wav", "-c:a", "pcm_s16le", rate=8000)
    wav = WAVE(path)
    wav.add_tags()
    for name, value in GAIN.items():
        wav.tags.add(TXXX(encoding=3, desc=name, text=value))
    wav.save()

    # A tag that can't be right: played by it, the song would be silent.
    broken = FLAC(encode("gain_broken.flac", "-c:a", "flac"))
    broken.update(
        {"REPLAYGAIN_TRACK_GAIN": "-700 dB", "REPLAYGAIN_TRACK_PEAK": "32767"}
    )
    broken.save()

    tags = [arg for n, v in GAIN.items() for arg in ("-metadata", f"{n}={v}")]
    encode("gain_mka.mka", "-c:a", "flac", *tags, rate=8000)


if __name__ == "__main__":
    main()
