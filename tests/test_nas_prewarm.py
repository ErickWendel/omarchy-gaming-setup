import importlib.machinery
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest

PREWARM = Path(__file__).parents[1] / "components/nas/omarchy-nas-prewarm"


def load():
    loader = importlib.machinery.SourceFileLoader("omarchy_nas_prewarm", str(PREWARM))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class PrewarmTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.m = load()
        self.m.PROC = str(self.dir / "proc")
        self.m.LEASE_DIR = str(self.dir / "lease")
        (self.dir / "proc").mkdir()
        (self.dir / "lease/steamapps").mkdir(parents=True)
        self.root = str(self.dir / "games")

    def tearDown(self):
        self.tmp.cleanup()

    def process(self, pid, *args):
        (self.dir / "proc" / str(pid)).mkdir()
        (self.dir / "proc" / str(pid) / "cmdline").write_bytes(b"\0".join(a.encode() for a in args) + b"\0")

    def manifest(self, appid, build):
        (self.dir / f"lease/steamapps/appmanifest_{appid}.acf").write_text(
            f'"AppState"\n{{\n\t"appid"\t\t"{appid}"\n\t"buildid"\t\t"{build}"\n}}\n')

    def test_prewarm_walks_every_folder(self):
        game = self.dir / "game"
        (game / "a/b").mkdir(parents=True)
        for path in ("x.bin", "a/y.bin", "a/b/z.bin"):
            (game / path).write_bytes(b"1")
        self.assertIn("3 files, 3 folders", self.m.prewarm(str(game)))

    def test_launches_finds_game_folders_on_the_share(self):
        exe = f"{self.root}/SteamLibrary/steamapps/common/Cyberpunk 2077/bin/x64/Cyberpunk2077.exe"
        self.process(10, "reaper", "SteamLaunch", "AppId=1091500", "--", "proton", "waitforexitandrun", exe)
        self.process(11, "/bin/sh", "-c", f'nfsmw-wheel-wrapper reaper SteamLaunch AppId=3000485560 -- "{self.root}/Games/NFS Most Wanted/speed.exe"')
        self.process(12, "reaper", "SteamLaunch", "AppId=5", "--", "/home/me/local-game/game.exe")  # not on the share
        self.process(13, "bash")
        found = sorted(self.m.launches(self.root))
        self.assertEqual(found, [
            (10, "1091500", f"{self.root}/SteamLibrary/steamapps/common/Cyberpunk 2077"),
            (11, "3000485560", f"{self.root}/Games/NFS Most Wanted"),
        ])

    def test_launches_skips_steam_runtimes_before_the_game(self):
        sniper = f"{self.root}/SteamLibrary/steamapps/common/SteamLinuxRuntime_sniper/_v2-entry-point"
        proton = f"{self.root}/SteamLibrary/steamapps/common/Proton 9.0 (Beta)/proton"
        game = f"{self.root}/Games/Need for Speed - Underground 2/SPEED2.exe"
        self.process(20, "reaper", "SteamLaunch", "AppId=2674037821", "--", sniper, "--verb=waitforexitandrun", "--", proton, "waitforexitandrun", game)
        self.process(21, "reaper", "SteamLaunch", "AppId=7", "--", sniper)  # only a runtime: nothing to prewarm
        self.assertEqual(list(self.m.launches(self.root)),
                         [(20, "2674037821", f"{self.root}/Games/Need for Speed - Underground 2")])

    def test_tick_prewarms_each_launch_once(self):
        self.process(10, "reaper", "SteamLaunch", "AppId=1", "--", f"{self.root}/Games/G/g.exe")
        runs, state, seen = [], {}, set()
        run = lambda folder, refresh: runs.append(folder) or "ok"
        self.m.tick(self.root, state, seen, run, now=lambda: 1000)
        self.m.tick(self.root, state, seen, run, now=lambda: 1001)
        self.assertEqual(runs, [f"{self.root}/Games/G"])

    def test_every_launch_is_prewarmed(self):
        runs, state, seen = [], {}, set()
        run = lambda folder, refresh: runs.append(folder) or "ok"
        self.process(10, "reaper", "SteamLaunch", "AppId=1", "--", f"{self.root}/Games/G/g.exe")
        self.m.tick(self.root, state, seen, run, now=lambda: 1000)
        os.rename(self.dir / "proc/10", self.dir / "gone")  # game quit
        self.m.tick(self.root, state, seen, run, now=lambda: 1001)
        os.rename(self.dir / "gone", self.dir / "proc/20")  # and started again
        self.m.tick(self.root, state, seen, run, now=lambda: 1002)
        self.assertEqual(len(runs), 2)

    def test_one_launch_with_several_processes_is_prewarmed_once(self):
        runs, state, seen = [], {}, set()
        run = lambda folder, refresh: runs.append(folder) or "ok"
        exe = f"{self.root}/Games/G/g.exe"
        self.process(10, "reaper", "SteamLaunch", "AppId=1", "--", exe)
        self.m.tick(self.root, state, seen, run, now=lambda: 1000)
        self.process(11, "steam-launch-wrapper", "SteamLaunch", "AppId=1", "--", exe)  # same launch
        self.m.tick(self.root, state, seen, run, now=lambda: 1001)
        self.assertEqual(len(runs), 1)

    def test_new_build_refreshes_attributes_first(self):
        exe = f"{self.root}/SteamLibrary/steamapps/common/G/g.exe"
        calls, state, seen = [], {}, set()
        run = lambda folder, refresh: calls.append(refresh) or "ok"
        self.manifest(7, 100)
        self.process(10, "reaper", "SteamLaunch", "AppId=7", "--", exe)
        self.m.tick(self.root, state, seen, run, now=lambda: 1000)
        self.assertEqual(calls, [False])  # first sighting: nothing to compare with
        os.rename(self.dir / "proc/10", self.dir / "gone")  # game quit
        self.m.tick(self.root, state, seen, run, now=lambda: 1001)
        self.manifest(7, 101)  # Steam updated the game on the desktop
        os.rename(self.dir / "gone", self.dir / "proc/20")
        self.m.tick(self.root, state, seen, run, now=lambda: 1002)
        self.assertEqual(calls, [False, True])
        self.assertEqual(state["7"]["build"], "101")

    def test_refresh_walk_still_counts_everything(self):
        game = self.dir / "game"
        (game / "a").mkdir(parents=True)
        (game / "a/x.bin").write_bytes(b"1")
        self.assertIn("1 files, 2 folders", self.m.prewarm(str(game), refresh=True))


if __name__ == "__main__":
    unittest.main()
