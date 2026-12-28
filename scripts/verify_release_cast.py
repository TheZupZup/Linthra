#!/usr/bin/env python3
"""Checks what a built artifact casts with.

Casting goes through the agent in the Rust core, which checks that a device is
a genuine Chromecast and never gives it a server address or a login (see
docs/design/cast-agent.md). The tests check that on the source tree. This
script reads the file a user installs (an APK, an AAB, the Linux tarball or the
Linux `.flatpak` bundle), so a release built from some other tree doesn't pass
quietly. For every ABI in it:

  * the compiled Dart (`libapp.so`) hands casting to the core's `CastDesk`, and
    has none of the Cast protocol in it: nothing but the agent talks to a
    device;
  * the Rust core (`liblinthra_core.so`) asks the device for its proof, and
    carries Google's root certificates byte for byte as the source tree has
    them. A swapped root is what would let an impostor through.

Releases from v0.2.6 until the agent had casting switched off. Rebuilding one
of those tags is checked the way it was then: its message saying so, and none
of the old cast code.

This is a byte search, not a proof. It can't see a second cast path under
another name, or what the code does with the bytes that it finds. The tests
are the evidence for that.

Anything unclear fails: an artifact with no compiled Dart, no Rust core, an
unknown type or an unreadable archive never counts as a pass.

Usage:

    python3 scripts/verify_release_cast.py dist/*.apk dist/*.aab
    python3 scripts/verify_release_cast.py --json report.json build/*.tar.gz
    python3 .release-tooling/scripts/verify_release_cast.py --tree . *.flatpak

`--tree` is the source the artifacts were built from: a release build checks
out the tag it builds, while this script comes from the workflow's revision.
Every artifact's SHA-256 is printed, and written to `--json`, so a release can
record which bytes were checked.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import tarfile
import tempfile
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent

# scripts/flatpak_bundle.py is imported lazily, only for a .flatpak.
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

# Android has one of each per ABI under lib/<abi>/ (an AAB nests that under
# base/), the Linux bundle has them side by side in lib/, and the Flatpak ships
# that same bundle under /app/lib/linthra/lib/.
DART = "libapp.so"
CORE = "liblinthra_core.so"

CONTAINMENT = Path("lib/core/services/cast/cast_containment.dart")
AGENT = Path("native/linthra_core/src/cast/agent.rs")
ROOTS = Path("native/linthra_core/src/cast/roots")

# Every one of them: a build that lost one refuses real devices, or stops
# checking for revoked ones.
ROOT_FILES = ("cast_root_ca.crt", "eureka_root_ca.crt", "cast_crl_root_ca.crt")


class VerificationError(Exception):
    """A reason this script cannot report success. Always fatal."""


@dataclass
class Expected:
    """What the libraries of one artifact have to hold, by library name."""

    build: str
    required: dict[str, dict[str, bytes]] = field(default_factory=dict)
    required_text: dict[str, tuple[str, ...]] = field(default_factory=dict)
    forbidden_text: dict[str, tuple[str, ...]] = field(default_factory=dict)

    @property
    def libraries(self) -> tuple[str, ...]:
        return tuple(dict.fromkeys([*self.required, *self.required_text]))


def expected_of(tree: Path) -> Expected:
    """What an artifact built from [tree] should hold."""
    if (tree / CONTAINMENT).is_file():
        return Expected(
            build="casting off",
            required_text={
                DART: (
                    containment_message(tree / CONTAINMENT),
                    "UnavailableCastService",
                )
            },
            forbidden_text={
                DART: (
                    "DefaultCastService",
                    "ChromecastCastTransport",
                    "urn:x-cast:com.google.cast.media",
                    "urn:x-cast:com.google.cast.receiver",
                )
            },
        )
    if not (tree / AGENT).is_file():
        raise VerificationError(
            f"{tree}: has neither {AGENT} nor {CONTAINMENT}, so this script "
            "cannot tell what its builds should cast with."
        )
    roots = {}
    for name in ROOT_FILES:
        try:
            roots[name] = (tree / ROOTS / name).read_bytes()
        except OSError as error:
            raise VerificationError(f"cannot read {name}: {error}") from error
        if not roots[name]:
            raise VerificationError(f"{name} is empty.")
    return Expected(
        build="cast agent",
        required={CORE: roots},
        required_text={
            DART: ("DefaultCastService", "CastDesk"),
            CORE: ("urn:x-cast:com.google.cast.tp.deviceauth",),
        },
        forbidden_text={DART: ("urn:x-cast", "ChromecastCastTransport")},
    )


def containment_message(source: Path) -> str:
    """Reads `CastContainment.userMessage` out of the Dart source.

    Taking the expected string from the checkout rather than hard-coding it here
    means editing the user-facing copy cannot silently turn this check into a
    search for a string nothing says any more. A message this cannot parse is an
    error, not a fallback.
    """
    try:
        text = source.read_text(encoding="utf-8")
    except OSError as error:
        raise VerificationError(f"cannot read {source}: {error}") from error

    match = re.search(r"static const String userMessage\s*=\s*(.*?);", text, re.DOTALL)
    if match is None:
        raise VerificationError(
            f"no `static const String userMessage` in {source}; this script "
            "cannot tell what a contained build should say."
        )

    # The literal is written as adjacent single-quoted parts across several
    # lines; Dart concatenates them, so join them in the same order.
    parts = re.findall(r"'([^']*)'", match.group(1))
    if not parts:
        raise VerificationError(f"could not parse the userMessage literal in {source}.")
    return "".join(parts)


def encodings_of(marker: str) -> list[bytes]:
    """Both ways Dart stores a string literal in an AOT snapshot: one byte per
    code unit where Latin-1 can hold it, else UTF-16. Rust text is the former.
    """
    candidates = [marker.encode("utf-16-le")]
    try:
        candidates.append(marker.encode("latin-1"))
    except UnicodeEncodeError:
        pass
    return candidates


def contains(blob: bytes, marker: str) -> bool:
    return any(encoded in blob for encoded in encodings_of(marker))


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _library(name: str) -> str:
    return name.rsplit("/", 1)[-1]


def libraries_in(path: Path) -> dict[str, bytes]:
    """Linthra's own libraries in the artifact, keyed by their path inside it."""
    suffixes = "".join(path.suffixes[-2:])
    if path.suffix in {".apk", ".aab", ".zip"}:
        return _zip_payloads(path)
    if suffixes in {".tar.gz", ".tar.xz"} or path.suffix == ".tgz":
        return _tar_payloads(path)
    if path.suffix == ".flatpak":
        return _flatpak_payloads(path)
    raise VerificationError(
        f"{path.name}: unknown artifact type; this script reads .apk, .aab, the "
        "Linux .tar.gz and the Linux .flatpak bundle."
    )


def _zip_payloads(path: Path) -> dict[str, bytes]:
    try:
        with zipfile.ZipFile(path) as archive:
            names = [
                name for name in archive.namelist() if _library(name) in (DART, CORE)
            ]
            return {name: archive.read(name) for name in names}
    except (OSError, zipfile.BadZipFile) as error:
        raise VerificationError(f"cannot read {path.name}: {error}") from error


def _tar_payloads(path: Path) -> dict[str, bytes]:
    payloads: dict[str, bytes] = {}
    try:
        with tarfile.open(path, "r:*") as archive:
            for member in archive.getmembers():
                if not member.isfile():
                    continue
                if _library(member.name) not in (DART, CORE):
                    continue
                handle = archive.extractfile(member)
                if handle is None:
                    raise VerificationError(f"{path.name}: cannot read {member.name}.")
                payloads[member.name] = handle.read()
    except (OSError, tarfile.TarError) as error:
        raise VerificationError(f"cannot read {path.name}: {error}") from error
    return payloads


def _flatpak_payloads(path: Path) -> dict[str, bytes]:
    """The payloads inside a `.flatpak`, read out of the bundle itself.

    A bundle is an OSTree static delta, not an archive Python can open, so this
    unpacks it with the same extractor scripts/flatpak_bundle.py uses for its
    own packaging checks - one way of opening a bundle, shared by both. Nothing
    is installed and no existing Flatpak installation is read or changed.

    A missing `flatpak`/`ostree` is an error, not a skip: the caller asked for
    this artifact to be verified, and a check that cannot run has not passed.
    """
    try:
        from flatpak_bundle import BundleError, extract_bundle
    except ImportError as error:  # pragma: no cover - packaging accident
        raise VerificationError(
            f"{path.name}: scripts/flatpak_bundle.py is not importable, so this "
            f"script cannot open a Flatpak bundle: {error}"
        ) from error

    payloads: dict[str, bytes] = {}
    with tempfile.TemporaryDirectory(prefix="linthra-cast-") as scratch:
        tree = Path(scratch) / "tree"
        try:
            extract_bundle(path, tree)
        except BundleError as error:
            raise VerificationError(f"cannot read {path.name}: {error}") from error
        for name in (DART, CORE):
            for payload in sorted(tree.rglob(name)):
                if payload.is_file():
                    payloads[str(payload.relative_to(tree))] = payload.read_bytes()
    return payloads


def verify_artifact(path: Path, expected: Expected) -> dict[str, object]:
    """Checks one artifact and returns what was found. Raises on any failure."""
    if not path.is_file():
        raise VerificationError(f"{path}: not a file.")

    found = {
        name: blob
        for name, blob in libraries_in(path).items()
        if _library(name) in expected.libraries
    }
    problems: list[str] = []

    # Every folder with one of the libraries needs them all: an ABI that has
    # its Dart and not its core was never checked, and wouldn't start either.
    folders = sorted({name.rpartition("/")[0] for name in found}) or [""]
    for folder in folders:
        for library in expected.libraries:
            name = f"{folder}/{library}" if folder else library
            if name not in found:
                problems.append(f"no {name} inside, so there is nothing to check.")

    for name, blob in sorted(found.items()):
        library = _library(name)
        for label, content in expected.required.get(library, {}).items():
            if content not in blob:
                problems.append(f"{name}: {label} of the source tree is not in it.")
        for text in expected.required_text.get(library, ()):
            if not contains(blob, text):
                problems.append(f"{name}: {text!r} is missing.")
        for text in expected.forbidden_text.get(library, ()):
            if contains(blob, text):
                problems.append(f"{name}: {text!r} is in it and must not be.")

    if problems:
        raise VerificationError(f"{path.name}:\n  - " + "\n  - ".join(problems))

    return {
        "artifact": path.name,
        "bytes": path.stat().st_size,
        "sha256": sha256_of(path),
        "libraries": sorted(found),
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Verify what built release artifacts cast with."
    )
    parser.add_argument("artifacts", nargs="+", type=Path)
    parser.add_argument(
        "--tree",
        type=Path,
        default=REPO_ROOT,
        help="The source the artifacts were built from (default: this checkout).",
    )
    parser.add_argument(
        "--json",
        type=Path,
        help="Write the per-artifact record (name, size, SHA-256) here.",
    )
    args = parser.parse_args(argv)

    try:
        expected = expected_of(args.tree)
    except VerificationError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1

    records: list[dict[str, object]] = []
    failures = 0
    for artifact in args.artifacts:
        try:
            record = verify_artifact(artifact, expected)
        except VerificationError as error:
            print(f"FAIL {error}", file=sys.stderr)
            failures += 1
            continue
        records.append(record)
        print(f"OK   {record['artifact']}  sha256={record['sha256']}")
        for library in record["libraries"]:
            print(f"       {library}")

    if args.json and records:
        args.json.write_text(
            json.dumps(records, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )

    if failures:
        print(
            f"\n{failures} artifact(s) did not verify. Do not publish them.",
            file=sys.stderr,
        )
        return 1

    print(f"\nVerified {len(records)} artifact(s): {expected.build}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
