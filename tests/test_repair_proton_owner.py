import contextlib
from importlib.machinery import SourceFileLoader
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = Path(__file__).parents[1] / "components/steam/repair-proton-owner"
LOADER = SourceFileLoader("repair_proton_owner", str(SCRIPT))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
sys.dont_write_bytecode = True
REPAIR = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(REPAIR)

OTHER = os.getuid() + 1


class RepairProtonOwnerTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.proton = self.root / "steamapps/common/Proton 11.0"
        (self.proton / "files").mkdir(parents=True)
        self.dll = self.proton / "files/a.dll"
        self.dll.write_text("dll")
        self.dll.chmod(0o555)
        os.utime(self.dll, (1000, 1000))
        (self.proton / "steampipe_fixups.json").write_text(
            json.dumps({"empty_dirs": [], "no_write_paths": ["files/a.dll", "files/gone.dll"]})
        )

    def run_main(self, *args):
        with mock.patch.object(sys, "argv", ["repair", "--steam-root", str(self.root), *args]), \
                contextlib.redirect_stdout(io.StringIO()) as out, contextlib.redirect_stderr(out):
            return REPAIR.main(), out.getvalue()

    def test_own_files_are_left_alone(self):
        inode = self.dll.stat().st_ino
        self.assertEqual(self.run_main(), (0, ""))
        self.assertEqual(self.dll.stat().st_ino, inode)

    def test_check_reports_without_changing(self):
        inode = self.dll.stat().st_ino
        status, output = self.run_main("--check", "--uid", str(OTHER))
        self.assertEqual(status, 1)
        self.assertIn("1 files belong to another account", output)
        self.assertEqual(self.dll.stat().st_ino, inode)

    def test_repair_replaces_the_build_with_an_identical_copy(self):
        inode = self.dll.stat().st_ino
        with mock.patch.object(REPAIR, "in_use", return_value=False):
            self.assertEqual(self.run_main("--uid", str(OTHER))[0], 0)
        after = self.dll.stat()
        self.assertNotEqual(after.st_ino, inode)
        self.assertEqual((after.st_mode & 0o777, after.st_mtime), (0o555, 1000))
        self.assertEqual([p.name for p in self.proton.parent.iterdir()], ["Proton 11.0"])

    def test_a_build_in_use_is_not_touched(self):
        inode = self.dll.stat().st_ino
        with mock.patch.object(REPAIR, "in_use", return_value=True):
            self.assertEqual(self.run_main("--uid", str(OTHER))[0], 1)
        self.assertEqual(self.dll.stat().st_ino, inode)


if __name__ == "__main__":
    unittest.main()
