"""Local bundle configuration is independent of the published release gate."""
import importlib.util
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("configure_updater", ROOT / "scripts/configure-updater.py")
CONFIG = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CONFIG)


class DevelopmentVersionTests(unittest.TestCase):
    def setUp(self):
        self.info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())

    def test_local_builds_preserve_version_identity_and_feed(self):
        key = (ROOT / "Resources/SparklePublicKey.txt").read_text().strip()
        for mode in ("debug", "release"):
            with self.subTest(mode=mode):
                result = CONFIG.configure(self.info, mode, key)
                self.assertEqual(result["CFBundleVersion"], "1.8.0")
                self.assertEqual(result["CFBundleShortVersionString"], "1.8.0")
                self.assertEqual(result["CFBundleIdentifier"], "com.aniketbudhwani.budsbar")
                self.assertEqual(result["SUFeedURL"], self.info["SUFeedURL"])

    def test_missing_or_divergent_versions_are_rejected(self):
        for field in ("CFBundleVersion", "CFBundleShortVersionString"):
            for value in (None, "1.7.0"):
                with self.subTest(field=field, value=value):
                    info = dict(self.info)
                    if value is None:
                        del info[field]
                    else:
                        info[field] = value
                    with self.assertRaisesRegex(ValueError, "CFBundleVersion"):
                        CONFIG.configure(info, "debug", None)
