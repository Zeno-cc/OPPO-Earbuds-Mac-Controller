"""Exercise installer failures in temporary destinations with shell tool stubs."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
APP = "OPPO Earbuds Mac Controller.app"


class InstallRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.destination = self.root / "Applications"
        self.destination.mkdir()
        self.old = self.destination / APP
        self.old.mkdir()
        (self.old / "previous-content").write_text("working installation")
        self.source = self.root / "download" / APP
        contents = self.source / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        binary = contents / "MacOS/BudsBar"
        binary.write_text("fixture executable")
        binary.chmod(0o755)
        info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
        info.update(CFBundleVersion="1.6.0", CFBundleShortVersionString="1.6.0",
                    SUPublicEDKey=(ROOT / "Resources/SparklePublicKey.txt").read_text().strip())
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        (contents / "Resources").mkdir()
        for name in ("Assets.car", "AppIcon.icns", "Sparkle-LICENSE.txt"):
            (contents / "Resources" / name).write_text("fixture")
        framework = contents / "Frameworks/Sparkle.framework"
        (framework / "Resources").mkdir(parents=True)
        (framework / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "2.9.6"}))
        (framework / "Sparkle").write_text("fixture")
        (framework / "Sparkle").chmod(0o755)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.stub("curl", 'while [ "$1" != -o ]; do shift; done; touch "$2"')
        self.stub("hdiutil", '''
if [ "$1" = attach ]; then
    while [ "$1" != -mountpoint ]; do shift; done
    /bin/cp -R "$INSTALL_FIXTURE" "$2/"
fi
''')
        self.stub("file", 'echo "Mach-O 64-bit executable arm64"')
        self.stub("codesign", '[ "${INSTALL_FAILURE:-}" != signature ]')
        self.stub("ditto", '''
if [ "${INSTALL_FAILURE:-}" = copy ]; then mkdir -p "$2"; touch "$2/partial"; exit 1; fi
/bin/cp -R "$1" "$2"
''')
        self.stub("mv", '''
if [ "${INSTALL_FAILURE:-}" = replace ]; then
    case "$1" in */new.app) exit 1;; esac
fi
/bin/mv "$@"
''')
        self.stub("xattr", '[ "${INSTALL_FAILURE:-}" != quarantine ]')
        self.stub("open", 'echo "$1" > "$INSTALL_LAUNCH_LOG"')

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        path.chmod(0o755)

    def run_install(self, failure=""):
        env = dict(os.environ, PATH=f"{self.bin}:/usr/bin:/bin:/usr/sbin:/sbin",
                   INSTALL_FIXTURE=str(self.source), INSTALL_FAILURE=failure,
                   INSTALL_LAUNCH_LOG=str(self.root / "launched"))
        return subprocess.run(["/bin/sh", str(ROOT / "install.sh"), str(self.destination)],
                              env=env, capture_output=True, text=True)

    def assert_preserved(self):
        self.assertEqual((self.old / "previous-content").read_text(), "working installation")
        self.assertFalse((self.root / "launched").exists())
        self.assertEqual(list(self.destination.glob(".budsbar-install.*")), [])

    def test_invalid_bundle_does_not_replace_old_app(self):
        info_path = self.source / "Contents/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info["CFBundleIdentifier"] = "different.application"
        info_path.write_bytes(plistlib.dumps(info))
        self.assertNotEqual(self.run_install().returncode, 0)
        self.assert_preserved()

    def test_invalid_signature_does_not_replace_old_app(self):
        self.assertNotEqual(self.run_install("signature").returncode, 0)
        self.assert_preserved()

    def test_partial_copy_does_not_replace_old_app(self):
        self.assertNotEqual(self.run_install("copy").returncode, 0)
        self.assert_preserved()

    def test_failed_replacement_restores_old_app(self):
        self.assertNotEqual(self.run_install("replace").returncode, 0)
        self.assert_preserved()

    def test_post_replace_failure_restores_old_app(self):
        self.assertNotEqual(self.run_install("quarantine").returncode, 0)
        self.assert_preserved()

    def test_success_installs_validated_app_and_launches_destination(self):
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertTrue((self.old / "Contents/MacOS/BudsBar").exists())
        self.assertFalse((self.old / "previous-content").exists())
        self.assertEqual((self.root / "launched").read_text().strip(), str(self.old))
        self.assertEqual(list(self.destination.glob(".budsbar-install.*")), [])

    def test_first_install_does_not_require_a_previous_app(self):
        shutil.rmtree(self.old)
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertTrue((self.old / "Contents/MacOS/BudsBar").exists())
        self.assertTrue((self.root / "launched").exists())


if __name__ == "__main__":
    unittest.main()
