#!/usr/bin/env python3
import importlib.util
import os
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "saves", Path(__file__).resolve().parents[1] / "components/emulators/saves.py")
saves = importlib.util.module_from_spec(spec)
spec.loader.exec_module(saves)
RA = saves.RETROARCH + "/saves"
RYU = ".config/Ryujinx/bis/"


def put(path, text, mtime=1000):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    os.utime(path, (mtime, mtime))


class SavesTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.emu = self.root / "Emulation"
        (self.emu / "saves/retroarch").mkdir(parents=True)
        (self.emu / "saves/retroarch/saves").symlink_to("/home/deck/gone")

    def pc(self, name, dry=False):
        home = self.root / name
        home.mkdir(exist_ok=True)
        return home, saves.Saves(home, self.emu, self.root / f"backup-{name}", dry)

    def test_dead_link_becomes_shared_folder(self):
        home, s = self.pc("a")
        put(home / RA / "game.srm", "a")
        s.run()
        shared = self.emu / "saves/retroarch/saves"
        self.assertFalse(shared.is_symlink())
        self.assertEqual((shared / "game.srm").read_text(), "a")
        self.assertEqual(os.readlink(home / RA), str(shared))
        self.assertEqual(self.pc("a")[1].run(), 0)

    def test_newest_save_wins_and_the_other_is_backed_up(self):
        a, s = self.pc("a")
        put(a / RA / "x.srm", "old", 1000)
        put(a / RA / "y.srm", "new", 3000)
        s.run()
        b, s = self.pc("b")
        put(b / RA / "x.srm", "newer", 2000)
        put(b / RA / "y.srm", "older", 2000)
        s.run()
        self.assertEqual((a / RA / "x.srm").read_text(), "newer")
        self.assertEqual((a / RA / "y.srm").read_text(), "new")
        kept = self.root / "backup-b/retroarch/saves"
        self.assertEqual((kept / "games-disk/x.srm").read_text(), "old")
        self.assertEqual((kept / "this-pc/y.srm").read_text(), "older")

    def test_ryujinx_is_never_mixed(self):
        a, s = self.pc("a")
        put(a / RYU / "user/save/01/0/data", "progress", 1000)
        put(a / RYU / "system/save/80/0/imkvdb.arc", "index-a", 1000)
        s.run()
        b, s = self.pc("b")
        put(b / RYU / "user/save/02/0/data", "other", 9000)
        put(b / RYU / "system/save/80/0/imkvdb.arc", "index-b", 9000)
        s.run()
        self.assertEqual((b / RYU / "system/save/80/0/imkvdb.arc").read_text(), "index-a")
        self.assertFalse((b / RYU / "user/save/02").exists())
        self.assertEqual((self.root / "backup-b/ryujinx/saves/before/02/0/data").read_text(), "other")

    def test_dry_run_changes_nothing(self):
        home, s = self.pc("a", dry=True)
        put(home / RA / "game.srm", "a")
        self.assertGreater(s.run(), 0)
        self.assertFalse((home / RA).is_symlink())
        self.assertTrue((self.emu / "saves/retroarch/saves").is_symlink())
        self.assertFalse((self.root / "backup-a").exists())

    def test_config_moves_only_without_local_data(self):
        home, s = self.pc("a")
        cfg = home / ".config/azahar-emu/qt-config.ini"
        put(cfg, "sdmc_directory=/x/\nsdmc_directory\\default=true\nuse_custom_storage=false\n")
        put(home / ".local/share/azahar-emu/sdmc/save", "x")
        s.run()
        self.assertIn("sdmc_directory=/x/", cfg.read_text())
        (home / ".local/share/azahar-emu/sdmc/save").unlink()
        self.pc("a")[1].run()
        self.assertEqual(cfg.read_text(), f"sdmc_directory={self.emu}/storage/azahar/sdmc/\n"
                         "sdmc_directory\\default=false\nuse_custom_storage=true\n")

    def test_stale_storage_link_is_repointed(self):
        link = self.emu / "saves/rpcs3/saves"
        link.parent.mkdir()
        link.symlink_to("/run/media/deck/gone")
        put(self.emu / "storage/rpcs3/dev_hdd0/home/00000001/savedata/s", "x")
        self.pc("a")[1].run()
        self.assertEqual((link / "s").read_text(), "x")


if __name__ == "__main__":
    unittest.main()
