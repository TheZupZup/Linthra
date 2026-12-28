#!/usr/bin/env python3
"""Unit tests for scripts/verify_release_cast.py.

    python3 test/tooling/verify_release_cast_test.py

What matters is that it says no when it should. Real APKs can't be built here,
so every artifact is a small archive with made-up libraries: the script only
searches bytes, so they stand in for the real ones. The expectations do come
from this repository.
"""

from __future__ import annotations

import hashlib
import io
import shutil
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import flatpak_bundle  # noqa: E402
import verify_release_cast as verifier  # noqa: E402

NOISE = b"\x00\x01flutter\x00snapshot\x00" * 8
NAMESPACE = "urn:x-cast:com.google.cast.tp.deviceauth"
MESSAGE = "Casting is off \u2014 everything else works."


def library(*parts: str | bytes, wide: bool = False) -> bytes:
    """Made-up machine code with [parts] in it."""
    encoding = "utf-16-le" if wide else "latin-1"
    blob = NOISE
    for part in parts:
        blob += (part if isinstance(part, bytes) else part.encode(encoding)) + NOISE
    return blob


def roots() -> dict[str, bytes]:
    return {
        name: (ROOT / verifier.ROOTS / name).read_bytes()
        for name in verifier.ROOT_FILES
    }


DART = library("DefaultCastService", "CastDesk")
CORE = library(NAMESPACE, *roots().values())


class ArtifactTestCase(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.tmp = Path(scratch.name)
        self.expected = verifier.expected_of(ROOT)

    def apk(self, entries: dict[str, bytes], name: str = "linthra.apk") -> Path:
        path = self.tmp / name
        with zipfile.ZipFile(path, "w") as archive:
            for entry, blob in entries.items():
                archive.writestr(entry, blob)
        return path

    def assert_refused(self, path: Path, *reasons: str):
        with self.assertRaises(verifier.VerificationError) as caught:
            verifier.verify_artifact(path, self.expected)
        for reason in reasons:
            self.assertIn(reason, str(caught.exception))


class AgentBuildTest(ArtifactTestCase):
    """Take a good artifact, break one thing, expect it to be caught."""

    def test_an_apk_passes_with_its_digest(self):
        apk = self.apk(
            {
                "lib/arm64-v8a/libapp.so": DART,
                "lib/arm64-v8a/liblinthra_core.so": CORE,
                "lib/x86_64/libapp.so": DART,
                "lib/x86_64/liblinthra_core.so": CORE,
                "lib/x86_64/libflutter.so": NOISE,
            }
        )

        record = verifier.verify_artifact(apk, self.expected)

        self.assertEqual(record["sha256"], hashlib.sha256(apk.read_bytes()).hexdigest())
        self.assertEqual(
            record["libraries"],
            [
                "lib/arm64-v8a/libapp.so",
                "lib/arm64-v8a/liblinthra_core.so",
                "lib/x86_64/libapp.so",
                "lib/x86_64/liblinthra_core.so",
            ],
        )

    def test_an_aab_and_a_linux_archive_pass(self):
        aab = self.apk(
            {
                "base/lib/x86_64/libapp.so": DART,
                "base/lib/x86_64/liblinthra_core.so": CORE,
            },
            "linthra.aab",
        )
        archive = self.tmp / "Linthra-linux-x64.tar.gz"
        with tarfile.open(archive, "w:gz") as tar:
            for name, blob in {"libapp.so": DART, "liblinthra_core.so": CORE}.items():
                info = tarfile.TarInfo(f"Linthra-linux-x64/lib/{name}")
                info.size = len(blob)
                tar.addfile(info, io.BytesIO(blob))

        for artifact in (aab, archive):
            record = verifier.verify_artifact(artifact, self.expected)
            self.assertEqual(len(record["libraries"]), 2)

    def refused_with(self, *reasons: str, dart: bytes = DART, core: bytes = CORE):
        """A second ABI with something wrong is enough."""
        self.assert_refused(
            self.apk(
                {
                    "lib/arm64-v8a/libapp.so": DART,
                    "lib/arm64-v8a/liblinthra_core.so": CORE,
                    "lib/x86_64/libapp.so": dart,
                    "lib/x86_64/liblinthra_core.so": core,
                }
            ),
            "lib/x86_64/",
            *reasons,
        )

    def test_dart_that_does_not_use_the_agent_is_refused(self):
        self.refused_with("CastDesk", dart=library("DefaultCastService"))

    def test_dart_that_speaks_cast_itself_is_refused(self):
        for text in ("urn:x-cast:com.google.cast.media", "ChromecastCastTransport"):
            for wide in (False, True):
                with self.subTest(text=text, wide=wide):
                    self.refused_with(
                        "must not be", dart=DART + library(text, wide=wide)
                    )

    def test_a_core_that_never_asks_for_the_proof_is_refused(self):
        self.refused_with("deviceauth", core=library(*roots().values()))

    def test_a_missing_or_changed_root_is_refused(self):
        for name, content in roots().items():
            others = [blob for other, blob in roots().items() if other != name]
            changed = content[:-1] + bytes([content[-1] ^ 1])
            with self.subTest(root=name):
                self.refused_with(name, core=library(NAMESPACE, *others))
                self.refused_with(name, core=library(NAMESPACE, changed, *others))

    def test_an_abi_without_its_core_is_refused(self):
        self.assert_refused(
            self.apk(
                {
                    "lib/arm64-v8a/libapp.so": DART,
                    "lib/arm64-v8a/liblinthra_core.so": CORE,
                    "lib/x86_64/libapp.so": DART,
                }
            ),
            "no lib/x86_64/liblinthra_core.so",
        )

    def test_what_cannot_be_read_is_refused(self):
        self.assert_refused(self.apk({"AndroidManifest.xml": b""}), "no libapp.so")
        notes = self.tmp / "notes.txt"
        notes.write_text("not an artifact", encoding="utf-8")
        self.assert_refused(notes, "unknown artifact type")
        broken = self.tmp / "broken.apk"
        broken.write_bytes(b"PK\x03\x04 not really a zip")
        self.assert_refused(broken, "cannot read")
        self.assert_refused(self.tmp / "never-built.apk", "not a file")


class FlatpakTest(ArtifactTestCase):
    """Unpacking a bundle is flatpak_bundle.py's job, so only that is faked."""

    def bundle(self, libraries: dict[str, bytes]) -> Path:
        def extract(_bundle: Path, destination: Path) -> str:
            target = destination / "files/lib/linthra/lib"
            target.mkdir(parents=True)
            for name, blob in libraries.items():
                (target / name).write_bytes(blob)
            return "app/io.github.thezupzup.linthra/x86_64/master"

        return self.extracted_by(extract)

    def extracted_by(self, extract) -> Path:
        self.addCleanup(
            setattr, flatpak_bundle, "extract_bundle", flatpak_bundle.extract_bundle
        )
        flatpak_bundle.extract_bundle = extract
        path = self.tmp / "Linthra-v0.2.7-x86_64.flatpak"
        path.write_bytes(b"not really an ostree static delta")
        return path

    def test_the_digest_is_the_bundles_own(self):
        bundle = self.bundle({"libapp.so": DART, "liblinthra_core.so": CORE})

        record = verifier.verify_artifact(bundle, self.expected)

        self.assertEqual(
            record["sha256"], hashlib.sha256(bundle.read_bytes()).hexdigest()
        )

    def test_a_bad_bundle_is_refused(self):
        self.assert_refused(
            self.bundle({"libapp.so": DART, "liblinthra_core.so": library()}),
            "deviceauth",
        )

    def test_an_empty_bundle_is_refused(self):
        self.assert_refused(self.bundle({}), "no libapp.so")

    def test_a_bundle_that_does_not_open_is_refused(self):
        def refuse(_bundle: Path, _destination: Path) -> str:
            raise flatpak_bundle.BundleError("ostree is not installed")

        self.assert_refused(self.extracted_by(refuse), "ostree is not installed")


class SourceTreeTest(ArtifactTestCase):
    """What to expect comes from the tree that the artifact was built from."""

    def contained_tree(self, source: str) -> Path:
        tree = self.tmp / "tree"
        target = tree / verifier.CONTAINMENT
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source, encoding="utf-8")
        return tree

    def test_a_release_with_casting_off_is_checked_as_it_was(self):
        self.expected = verifier.expected_of(
            self.contained_tree(
                "abstract final class CastContainment {\n"
                "  static const String userMessage =\n"
                "      'Casting is off \u2014 '\n"
                "      'everything else works.';\n"
                "}\n"
            )
        )
        good = library(MESSAGE, "UnavailableCastService", wide=True)

        verifier.verify_artifact(
            self.apk({"lib/arm64-v8a/libapp.so": good}), self.expected
        )
        self.assert_refused(
            self.apk({"lib/arm64-v8a/libapp.so": library("UnavailableCastService")}),
            "everything else works",
        )
        for text in self.expected.forbidden_text[verifier.DART]:
            with self.subTest(text=text):
                self.assert_refused(
                    self.apk({"lib/arm64-v8a/libapp.so": good + library(text)}), text
                )

    def test_a_tree_that_says_nothing_is_an_error(self):
        with self.assertRaises(verifier.VerificationError):
            verifier.expected_of(self.tmp / "nowhere")
        with self.assertRaises(verifier.VerificationError):
            verifier.expected_of(self.contained_tree("class CastContainment {}\n"))

    def test_a_tree_without_its_roots_is_an_error(self):
        tree = self.tmp / "tree"
        (tree / verifier.AGENT).parent.mkdir(parents=True)
        (tree / verifier.AGENT).write_text("", encoding="utf-8")
        shutil.copytree(ROOT / verifier.ROOTS, tree / verifier.ROOTS)
        verifier.expected_of(tree)

        (tree / verifier.ROOTS / "cast_root_ca.crt").write_bytes(b"")
        with self.assertRaises(verifier.VerificationError):
            verifier.expected_of(tree)
        (tree / verifier.ROOTS / "cast_root_ca.crt").unlink()
        with self.assertRaises(verifier.VerificationError):
            verifier.expected_of(tree)


class CommandLineTest(ArtifactTestCase):
    """The exit code is what the workflows read."""

    def test_the_record_holds_what_passed_and_one_failure_fails_the_run(self):
        good = self.apk(
            {"lib/x86_64/libapp.so": DART, "lib/x86_64/liblinthra_core.so": CORE},
            "good.apk",
        )
        bad = self.apk({"lib/x86_64/libapp.so": DART}, "bad.apk")
        record = self.tmp / "record.json"

        self.assertEqual(verifier.main([str(good), "--json", str(record)]), 0)
        self.assertIn('"sha256"', record.read_text(encoding="utf-8"))
        self.assertEqual(verifier.main([str(good), str(bad)]), 1)
        self.assertEqual(
            verifier.main([str(good), "--tree", str(self.tmp / "nowhere")]), 1
        )


class WorkflowTest(unittest.TestCase):
    """The release workflows skip a tag older than what is checked. If they
    looked for a file that has moved, they would skip every release."""

    def test_they_know_a_tree_that_is_checked_as_the_script_does(self):
        self.assertTrue((ROOT / verifier.AGENT).is_file())
        for name in ("android-release-build", "linux-desktop-build", "flatpak-build"):
            with self.subTest(name):
                workflow = (ROOT / f".github/workflows/{name}.yml").read_text()
                for path in (verifier.AGENT, verifier.CONTAINMENT):
                    self.assertIn(f"[ ! -f {path.as_posix()} ]", workflow)


if __name__ == "__main__":
    unittest.main()
