"""Release CLI rejects wrong versions before accessing signing/build tools."""
from pathlib import Path
import base64
import plistlib
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[2]


class ReleaseVersionTests(unittest.TestCase):
    def test_unsupported_versions_fail_before_build_or_signing(self):
        for script in ("prepare-release.sh", "verify-release.sh"):
            for version in ("1.6.0", "1.8.0", "1.9.0"):
                with self.subTest(script=script, version=version):
                    result = subprocess.run(["bash", str(ROOT / "scripts" / script), version],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 2, result.stderr)

    def test_current_version_requires_actual_assets(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "Resources").mkdir()
            verify = root / "scripts/verify-release.sh"
            verify.write_bytes((ROOT / "scripts/verify-release.sh").read_bytes())
            info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
            info.update(CFBundleVersion="1.7.0", CFBundleShortVersionString="1.7.0")
            (root / "Resources/Info.plist").write_bytes(plistlib.dumps(info))
            result = subprocess.run(["bash", str(verify), "1.7.0", directory],
                                    capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("Missing release asset", result.stderr)

    def test_mismatched_source_fails_before_build(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "Resources").mkdir()
            for field in ("CFBundleVersion", "CFBundleShortVersionString"):
                info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
                info.update(CFBundleVersion="1.7.0", CFBundleShortVersionString="1.7.0")
                info[field] = "1.8.0"
                (root / "Resources/Info.plist").write_bytes(plistlib.dumps(info))
                for script in ("prepare-release.sh", "verify-release.sh"):
                    copy = root / "scripts" / script
                    copy.write_bytes((ROOT / "scripts" / script).read_bytes())
                    result = subprocess.run(["bash", str(copy), "1.7.0"], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1)
                    self.assertIn(f"Candidate {field} must be 1.7.0", result.stderr)

    def verify_identity_fixture(self, dmg_key, version="1.7.0"):
        """Real release verifier/plists/ZIP/XML; native signing and mount are stubbed."""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scripts = root / "scripts"
            tools = root / "tools"
            resources = root / "Resources"
            assets = root / "assets"
            for folder in (scripts, tools, resources, assets):
                folder.mkdir()
            key = (ROOT / "Resources/SparklePublicKey.txt").read_text().strip()
            (resources / "SparklePublicKey.txt").write_text(key)
            info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
            info.update(CFBundleVersion=version, CFBundleShortVersionString=version, SUPublicEDKey=key)
            (resources / "Info.plist").write_bytes(plistlib.dumps(info))
            archive = assets / f"BudsBar-{version}.zip"
            with zipfile.ZipFile(archive, "w") as zipped:
                zipped.writestr("OPPO Earbuds Mac Controller.app/Contents/Info.plist", plistlib.dumps(info))
            feed = assets / "appcast.xml"
            feed.write_text(f'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:version>{version}</sparkle:version>
<sparkle:shortVersionString>{version}</sparkle:shortVersionString>
<enclosure url="https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v{version}/BudsBar-{version}.zip"
length="{archive.stat().st_size}" sparkle:edSignature="fixture-signature"/>
</item></channel></rss>''')
            (assets / f"OPPO-Earbuds-Mac-Controller-v{version}-macOS.dmg").write_text("fixture image")
            dmg_info = dict(info, SUPublicEDKey=dmg_key)
            dmg_source = root / "dmg-Info.plist"
            dmg_source.write_bytes(plistlib.dumps(dmg_info))
            (scripts / "sparkle-paths.sh").write_text(
                'sparkle_paths() { SPARKLE_BIN="$1/tools"; SPARKLE_ACCOUNT=fixture; }\n')
            generate = tools / "generate_keys"
            generate.write_text('#!/bin/sh\ncat "' + str(resources / "SparklePublicKey.txt") + '"\n')
            generate.chmod(0o755)
            sign = tools / "sign_update"
            sign.write_text("#!/bin/sh\nexit 0\n")
            sign.chmod(0o755)
            # This isolates release-level key comparison from native bundle/signature tests.
            bundle_calls = root / "bundle-calls.txt"
            (scripts / "verify-app-bundle.sh").write_text(
                '#!/bin/bash\nset -eu\n'
                '[ "$2" = --distribution ] || exit 64\n'
                '/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1/Contents/Info.plist" >> "'
                + str(bundle_calls) + '"\n')
            mount = tools / "hdiutil"
            mount.write_text('''#!/bin/sh
set -eu
if [ "$1" = attach ]; then
    while [ "$1" != -mountpoint ]; do shift; done
    mkdir -p "$2/OPPO Earbuds Mac Controller.app/Contents"
    cp "''' + str(dmg_source) + '''" "$2/OPPO Earbuds Mac Controller.app/Contents/Info.plist"
fi
''')
            mount.chmod(0o755)
            verifier = scripts / "verify-release.sh"
            verifier.write_text((ROOT / "scripts/verify-release.sh").read_text().replace(
                "/usr/bin/hdiutil", '"' + str(mount) + '"'))
            result = subprocess.run(["bash", str(verifier), version, str(assets)],
                                    capture_output=True, text=True)
            # Both actual extracted ZIP and mounted DMG Apps reach the shared bundle validator.
            self.assertEqual(bundle_calls.read_text().splitlines(), [version, version], result.stdout + result.stderr)
            return result

    def test_dmg_and_signed_zip_require_the_same_production_public_key(self):
        production = (ROOT / "Resources/SparklePublicKey.txt").read_text().strip()
        different = base64.b64encode(bytes([1]) * 32).decode()
        self.assertNotEqual(different, production)
        result = self.verify_identity_fixture(different)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("DMG public key does not match", result.stderr)

    def test_matching_dmg_and_zip_identity_passes_fixture_verification(self):
        production = (ROOT / "Resources/SparklePublicKey.txt").read_text().strip()
        result = self.verify_identity_fixture(production)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Release DMG, signed ZIP and signed appcast verified.", result.stdout)


if __name__ == "__main__":
    unittest.main()
