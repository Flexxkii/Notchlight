#!/usr/bin/env python3
"""Negative and positive checks using disposable source and package layouts."""

import importlib.util
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("release", SCRIPTS / "verify-release.py")
RELEASE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RELEASE)


class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / "build/Notchlight.app"
        self.host = self.app / "Contents"
        self.widget = self.host / "PlugIns/NotchlightWidgets.appex/Contents"
        self.version = {"CFBundleShortVersionString": "1.3.3", "CFBundleVersion": "14",
                        "NotchlightSourceRevision": "a" * 40}
        for folder in (self.root / "Resources", self.root / "WidgetExtension", self.host, self.widget):
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "Info.plist").write_bytes(plistlib.dumps(self.version))
        (self.root / "scripts").mkdir()
        shutil.copy2(SCRIPTS / "sync-legal.sh", self.root / "scripts")
        for doc in ("LICENSE", "TERMS.md", "PRIVACY.md", "THIRD_PARTY_NOTICES.md"):
            (self.root / doc).write_text("current")
        subprocess.run([str(self.root / "scripts/sync-legal.sh")], check=True)

    def test_inconsistent_sources(self):
        for key in ("CFBundleVersion", "CFBundleShortVersionString"):
            with self.subTest(key=key):
                (self.root / "WidgetExtension/Info.plist").write_bytes(plistlib.dumps({**self.version, key: "9"}))
                with self.assertRaisesRegex(ValueError, "mismatch"):
                    RELEASE.check_sources(self.root)

    def test_stale_document(self):
        (self.root / "Sources/Notchlight/Resources/Legal/PRIVACY.md").write_text("stale")
        result = subprocess.run([str(self.root / "scripts/sync-legal.sh"), "--check"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("PRIVACY.md", result.stderr)

    def test_package_version_and_revision(self):
        expected = RELEASE.check_sources(self.root)
        with self.assertRaisesRegex(ValueError, "revision"):
            RELEASE.package_identity(self.app, expected, "b" * 40)
        (self.widget / "Info.plist").write_bytes(plistlib.dumps({**self.version, "CFBundleVersion": "13"}))
        with self.assertRaisesRegex(ValueError, "version"):
            RELEASE.package_identity(self.app, expected, "a" * 40)

    def test_outdated_packaged_document(self):
        legal = self.host / "Resources/Notchlight_Notchlight.bundle/Contents/Resources/Legal"
        shutil.copytree(self.root / "Sources/Notchlight/Resources/Legal", legal)
        RELEASE.check_bundled_documents(self.app, self.root)
        (legal / "PRIVACY.md").write_text("stale")
        with self.assertRaisesRegex(ValueError, "PRIVACY.md"):
            RELEASE.check_bundled_documents(self.app, self.root)

    def test_package_records_the_executable(self):
        expected = RELEASE.check_sources(self.root)
        (self.host / "MacOS").mkdir()
        shutil.copyfile("/usr/bin/true", self.host / "MacOS/Notchlight")
        manifest = RELEASE.package_identity(self.app, expected, "a" * 40)
        self.assertEqual(manifest["host"], expected)
        self.assertEqual(manifest["widget"], expected)
        self.assertEqual(manifest["revision"], "a" * 40)
        self.assertTrue(manifest["executableUUIDs"])


if __name__ == "__main__":
    unittest.main()
