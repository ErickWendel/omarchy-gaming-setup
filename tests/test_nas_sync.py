import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).parents[1] / "components/nas"))
import omarchy_nas_sync as s  # noqa: E402


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.pc, self.lap = self.dir / "pc", self.dir / "lap"
        self.pc.mkdir()
        self.lap.mkdir()
        self.base = {}
        self.clock = 1_700_000_000

    def tearDown(self):
        self.tmp.cleanup()

    def put(self, side, rel, text):
        path = side / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        self.clock += 10
        os.utime(path, (self.clock, self.clock))

    def sync(self, winner=None, **kw):
        plan = s.make_plan(self.base, s.scan(str(self.lap)), s.scan(str(self.pc)))
        s.settle(plan, str(self.lap), str(self.pc), winner)
        self.left = s.apply(plan, str(self.lap), str(self.pc), self.base,
                            backup_local=str(self.dir / "bl"), backup_remote=str(self.dir / "br"), **kw)
        return plan

    def seeded(self):
        self.put(self.pc, "game.exe", "v1")
        self.put(self.pc, "data/a.pak", "aaaa")
        self.put(self.pc, "data/b.pak", "bbbb")
        self.sync()

    def test_first_download_then_nothing_to_do(self):
        self.seeded()
        self.assertEqual((self.lap / "data/a.pak").read_text(), "aaaa")
        self.assertTrue(self.sync().settled)

    def test_hard_links_download_once(self):
        def fake(src, dst):
            Path(dst).write_bytes(Path(src).read_bytes())
            return True
        self.put(self.pc, "Data/a.pak", "aaaa")
        (self.pc / "ModData").mkdir()
        for name in ("a.pak", "again.pak"):
            os.link(self.pc / "Data/a.pak", self.pc / "ModData" / name)
        files = s.scan(str(self.pc))
        self.assertEqual(files.total(), 4)
        plan = s.make_plan({}, s.scan(str(self.lap)), files)
        self.assertEqual((plan.bytes("pull"), plan.bytes("pull", {})), (12, 4))
        moved = []
        with mock.patch.object(s, "clone", side_effect=fake) as clone:
            self.sync(progress=moved.append)
            self.assertEqual((sum(moved), clone.call_count), (4, 2))
            os.link(self.pc / "Data/a.pak", self.pc / "ModData/late.pak")
            plan = s.make_plan(self.base, s.scan(str(self.lap)), s.scan(str(self.pc)))
            self.assertEqual(plan.bytes("pull", self.base), 0)
            # The laptop's copy changed: it no longer holds the PC's data.
            for name in ("Data/a.pak", "ModData/a.pak", "ModData/again.pak"):
                self.put(self.lap, name, "mine")
            self.sync()
        self.assertEqual((self.lap / "ModData/late.pak").read_text(), "aaaa")

    def test_hard_links_are_copied_where_cloning_is_impossible(self):
        self.put(self.pc, "a", "aaaa")
        os.link(self.pc / "a", self.pc / "b")
        with mock.patch.object(s, "clone", return_value=False):
            self.sync()
        self.assertEqual((self.lap / "b").read_text(), "aaaa")
        self.assertTrue(self.sync().settled)

    def test_one_sided_changes_travel_both_ways(self):
        self.seeded()
        self.put(self.pc, "game.exe", "v2")
        self.put(self.lap, "data/a.pak", "AAAA")
        self.put(self.lap, "mods/new.pak", "mod")
        self.sync()
        self.assertEqual((self.lap / "game.exe").read_text(), "v2")
        self.assertEqual((self.pc / "data/a.pak").read_text(), "AAAA")
        self.assertEqual((self.pc / "mods/new.pak").read_text(), "mod")
        self.assertEqual((self.dir / "br/data/a.pak").read_text(), "aaaa")
        self.assertTrue(self.sync().settled)

    def test_conflict_touches_neither_side(self):
        self.seeded()
        self.put(self.pc, "game.exe", "pc")
        self.put(self.lap, "game.exe", "laptop")
        self.assertEqual(self.sync().conflicts, ["game.exe"])
        self.assertEqual((self.pc / "game.exe").read_text(), "pc")
        self.assertEqual((self.lap / "game.exe").read_text(), "laptop")
        self.assertEqual(self.sync().conflicts, ["game.exe"])
        self.sync("local")
        self.assertEqual((self.pc / "game.exe").read_text(), "laptop")
        self.assertEqual((self.dir / "br/game.exe").read_text(), "pc")
        self.assertTrue(self.sync().settled)

    def test_same_update_on_both_sides_is_not_a_conflict(self):
        self.seeded()
        self.put(self.pc, "game.exe", "v2")
        self.put(self.lap, "game.exe", "v2")
        self.assertEqual(self.sync().conflicts, [])
        self.assertTrue(self.sync().settled)

    def test_deletions_are_reported_not_repeated(self):
        self.seeded()
        (self.lap / "data/a.pak").unlink()
        (self.pc / "data/b.pak").unlink()
        plan = self.sync()
        self.assertEqual((plan.deleted_local, plan.deleted_remote), (["data/a.pak"], ["data/b.pak"]))
        self.assertTrue((self.pc / "data/a.pak").exists() and (self.lap / "data/b.pak").exists())
        s.delete_files(plan.deleted_local, str(self.pc), 1, self.base, str(self.dir / "gone"))
        self.assertFalse((self.pc / "data/a.pak").exists())
        self.assertEqual((self.dir / "gone/data/a.pak").read_text(), "aaaa")

    def test_broken_local_copy_is_never_pushed(self):
        self.seeded()
        self.put(self.lap, "game.exe", "half")
        self.put(self.lap, "half-new.pak", "half")
        self.sync("remote-only")
        self.assertEqual((self.lap / "game.exe").read_text(), "v1")
        self.assertFalse((self.pc / "half-new.pak").exists())

    def test_empty_or_unreadable_desktop_stops_the_sync(self):
        self.seeded()
        with self.assertRaises(s.Unavailable):
            s.make_plan(self.base, s.scan(str(self.lap)), {})
        with self.assertRaises(s.Unavailable):
            s.scan(str(self.dir / "missing"))
        with mock.patch("os.scandir", side_effect=OSError(5, "I/O error")):
            with self.assertRaises(s.Unavailable):
                s.scan(str(self.pc))

    def test_corrupt_base_raises(self):
        (self.dir / "base.json").write_text("{")
        with self.assertRaises(ValueError):
            s.load_base(str(self.dir / "base.json"))

    def test_cancelled_download_resumes(self):
        self.put(self.pc, "big.pak", "x" * 100)
        with mock.patch.object(s, "CHUNK", 10):
            calls = []
            with self.assertRaises(s.Cancelled):
                self.sync(progress=calls.append, stop=lambda: sum(calls) >= 50)
            self.assertFalse((self.lap / "big.pak").exists())
            calls.clear()
            self.sync(progress=calls.append)
        self.assertEqual(calls[0], 50)
        self.assertEqual((self.lap / "big.pak").read_text(), "x" * 100)
        self.assertEqual([p.name for p in self.lap.iterdir()], ["big.pak"])

    def test_blocks_read_ahead_land_in_order(self):
        data = bytes(range(256)) * 40 + b"tail"
        (self.pc / "big.pak").write_bytes(data)
        with mock.patch.object(s, "CHUNK", 100):
            calls = []
            self.sync(progress=calls.append)
        self.assertEqual((self.lap / "big.pak").read_bytes(), data)
        self.assertEqual(sum(calls), len(data))

    def test_failed_read_ahead_keeps_no_file(self):
        self.put(self.pc, "big.pak", "x" * 1000)
        real = os.pread

        def flaky(fd, length, offset):
            if offset >= 500:
                raise OSError(5, "I/O error")
            return real(fd, length, offset)
        with mock.patch.object(s, "CHUNK", 10):
            with mock.patch("os.pread", side_effect=flaky), self.assertRaises(OSError):
                self.sync()
            self.assertFalse((self.lap / "big.pak").exists())
            self.sync()
        self.assertEqual((self.lap / "big.pak").read_text(), "x" * 1000)

    def test_target_changed_after_the_scan_is_left_alone(self):
        self.seeded()
        self.put(self.lap, "game.exe", "laptop")
        plan = s.make_plan(self.base, s.scan(str(self.lap)), s.scan(str(self.pc)))
        self.put(self.pc, "game.exe", "played on the PC meanwhile")
        self.assertEqual(s.apply(plan, str(self.lap), str(self.pc), self.base), ["game.exe"])
        self.assertEqual((self.pc / "game.exe").read_text(), "played on the PC meanwhile")

    def test_busy_desktop_holds_pushes_only(self):
        self.seeded()
        self.put(self.lap, "game.exe", "laptop")
        self.put(self.pc, "data/a.pak", "new")
        self.sync(may_push=lambda: False)
        self.assertEqual(self.left, ["game.exe"])
        self.assertEqual((self.pc / "game.exe").read_text(), "v1")
        self.assertEqual((self.lap / "data/a.pak").read_text(), "new")

    def test_links_never_lead_out(self):
        (self.dir / "outside").mkdir()
        os.symlink(self.dir / "outside", self.lap / "data")
        self.put(self.pc, "data/a.pak", "aaaa")
        with self.assertRaises(ValueError):
            self.sync()
        self.assertEqual(list((self.dir / "outside").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
