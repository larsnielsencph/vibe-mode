"""Exercise the installed helper's actual shell logic against a private fake pmset."""
import pathlib
import plistlib
import shlex
import subprocess
import tempfile
import unittest

INSTALLER = pathlib.Path(__file__).with_name("install-passwordless-pmset.sh").read_text()
HELPER = INSTALLER.split("<<'POWER'\n", 1)[1].split("\nPOWER\n", 1)[0]
MARKER = "/private/var/db/dk.lars.vibemode.active"


class PowerHelperTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name)
        self.marker = self.root / "active"
        self.flag = self.root / "flag"
        self.flag.write_text("0")
        # Never execute the installer, sudo or the real power utility.
        fake = """mock_power() {
            if [ "$1" = -g ]; then
                [ ! -e unreadable ] || return 5
                printf 'SleepDisabled %s\\n' "$(cat flag)"
            else
                [ "$1" = -a ] && [ "$2" = disablesleep ] || exit 2
                [ -d active ] || exit 3
                [ ! -e denied ] || exit 4
                if [ ! -e ignore ]; then printf '%s' "$3" >flag; fi
                if [ -e lose_readback ]; then touch unreadable; fi
            fi
        }
        """
        mock = HELPER.replace("/usr/bin/pmset", "mock_power").replace(MARKER, "active")
        self.assertNotIn("pmset", mock)
        self.assertNotIn("/private/", mock)
        self.script = fake + mock

    def toggle(self, *args, success=True):
        result = subprocess.run(["/bin/sh", "-c", self.script, "power", *args],
                                cwd=self.root, capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode == 0, success, result.stderr)

    def test_round_trip_and_retry(self):
        self.toggle("1")
        self.assertTrue(self.marker.is_dir())
        self.assertEqual(self.flag.read_text(), "1")
        for fault in ("denied", "ignore"):
            path = self.root / fault
            path.touch()
            self.toggle("0", success=False)
            self.assertTrue(self.marker.is_dir())
            path.unlink()
        self.toggle("0")
        self.assertFalse(self.marker.exists())
        self.assertEqual(self.flag.read_text(), "0")

    def test_external_flag_and_boot_without_marker(self):
        self.flag.write_text("1")
        self.toggle("1", success=False)
        self.toggle("0")
        self.assertEqual(self.flag.read_text(), "1")
        self.assertFalse(self.marker.exists())

    def test_interrupted_after_write_then_boot_recovery(self):
        # A separate helper process handles each step, including the boot retry.
        fault = self.root / "lose_readback"
        fault.touch()
        self.toggle("1", success=False)
        self.assertEqual(self.flag.read_text(), "1")
        self.assertTrue(self.marker.is_dir())
        self.toggle("0", success=False)
        self.assertEqual(self.flag.read_text(), "0")
        self.assertTrue(self.marker.is_dir())
        fault.unlink()
        (self.root / "unreadable").unlink()
        self.toggle("0")
        self.assertFalse(self.marker.exists())
        self.assertEqual(self.flag.read_text(), "0")

    def test_pending_marker_prevents_another_activation(self):
        self.marker.mkdir()
        self.toggle("1", success=False)
        self.assertEqual(self.flag.read_text(), "0")
        self.assertTrue(self.marker.is_dir())
        self.toggle("0")
        self.assertFalse(self.marker.exists())

    def test_failed_activation_and_recovery(self):
        (self.root / "denied").touch()
        self.toggle("1", success=False)
        self.assertTrue(self.marker.is_dir())
        (self.root / "denied").unlink()
        self.toggle("0")
        self.assertFalse(self.marker.exists())

    def test_unknown_flag_and_invalid_arguments(self):
        self.flag.write_text("10")
        self.toggle("1", success=False)
        self.toggle("2", success=False)
        self.toggle("0", "1", success=False)
        self.assertFalse(self.marker.exists())

    def test_boot_and_permissions(self):
        path = INSTALLER.split("\nhelper=", 1)[1].splitlines()[0]
        xml = INSTALLER.split("<<PLIST\n", 1)[1].split("\nPLIST\n", 1)[0]
        plist = plistlib.loads(xml.replace("$helper", path).encode())
        self.assertEqual(plist["ProgramArguments"], [path, "0"])
        self.assertTrue(plist["RunAtLoad"])
        self.assertNotIn("launchctl bootstrap", INSTALLER)
        template = next(line for line in INSTALLER.splitlines() if line.startswith("printf '#"))
        rule = shlex.split(template)[1].replace("\\n", "\n") % (501, path, path)
        self.assertEqual(rule, f"#501 ALL=(root) NOPASSWD: {path} 0, {path} 1\n")
        file = self.root / "rule"
        file.write_text(rule)
        subprocess.run(["/usr/sbin/visudo", "-cf", str(file)], check=True)


class InstallerTests(unittest.TestCase):
    def test_running_app_or_interrupted_session_blocks_replacement(self):
        installer = pathlib.Path(__file__).with_name("install-local.sh").read_text()
        # Run just the preflight with a fake process lookup. No build or install.
        guard = installer.split("check_idle() {", 1)[1].split("\n}", 1)[0]
        guard = guard.replace("/usr/bin/pgrep -x VibeMode", 'test "$1" = running')
        guard = guard.replace(MARKER, "active")
        with tempfile.TemporaryDirectory() as root:
            def check(state):
                return subprocess.run(["/bin/sh", "-ec", guard, "guard", state],
                                      cwd=root, capture_output=True, timeout=5).returncode
            self.assertEqual(check("idle"), 0)
            self.assertNotEqual(check("running"), 0)
            (pathlib.Path(root) / "active").mkdir()
            self.assertNotEqual(check("idle"), 0)


if __name__ == "__main__":
    unittest.main()
