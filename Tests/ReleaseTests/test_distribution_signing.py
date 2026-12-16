"""Exercise the distribution policy without accessing any signing identities."""
from pathlib import Path
import subprocess
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/distribution-signing.sh"
TEAM = "ABCDE12345"
IDENTITY = f"Developer ID Application: Fixture ({TEAM})"
VALID = f"Authority={IDENTITY}\nTeamIdentifier={TEAM}\nTimestamp=fixture\nCodeDirectory flags=0x10000(runtime)"


class DistributionSigningTests(unittest.TestCase):
    def verify(self, display, identity=IDENTITY, team=TEAM, trusted=True):
        policy = SCRIPT.read_text().replace("/usr/bin/codesign", "fixture_codesign")
        stub = '''
fixture_codesign() {
    if [[ "$1" == --verify ]]; then
        [[ "$*" == *100.6.1.13* && "$*" == *"$BUDSBAR_TEAM_ID"* && "$TRUSTED" == yes ]] || return 1
    else
        printf '%s\\n' "$DISPLAY_FIXTURE"
    fi
}
verify_distribution_signature fixture.app
'''
        return subprocess.run(["/bin/bash", "-eu", "-c", policy + stub],
                              env={"BUDSBAR_SIGN_IDENTITY": identity, "BUDSBAR_TEAM_ID": team,
                                   "DISPLAY_FIXTURE": display, "TRUSTED": "yes" if trusted else "no",
                                   "PATH": "/usr/bin:/bin"}, capture_output=True, text=True)

    def test_expected_developer_id(self):
        result = self.verify(VALID)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_reject_invalid_signature_or_configuration(self):
        for display in ("Signature=adhoc", VALID.replace("TeamIdentifier=", "Missing="),
                        VALID.replace("TeamIdentifier=" + TEAM, "TeamIdentifier=OTHER12345"),
                        VALID.replace("Developer ID Application", "Apple Development"),
                        VALID.replace("Timestamp=", "Signed Time="), VALID.replace("runtime", "none")):
            with self.subTest(display=display):
                self.assertNotEqual(self.verify(display).returncode, 0)
        self.assertNotEqual(self.verify(VALID, trusted=False).returncode, 0)
        self.assertNotEqual(self.verify(VALID, team="").returncode, 0)
        for identity in ("-", "", f"Apple Development: Fixture ({TEAM})", "Developer ID Application: Other (OTHER12345)"):
            self.assertNotEqual(self.verify(VALID, identity=identity).returncode, 0)
