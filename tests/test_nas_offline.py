"""omarchy-nas-offline on scratch folders: no network, mounts, Steam or systemd."""
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

import vdf

NAS = Path(__file__).parents[1] / "components/nas"
APPS = "SteamLibrary/steamapps"


def load(name):
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader(name.replace("-", "_"), str(NAS / name))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


class Offline(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = self.dir = Path(self.tmp.name)
        m = self.m = load("omarchy-nas-offline")
        m.DATA, m.STATE, m.STEAM = f"{d}/data", f"{d}/state", f"{d}/lapsteam"
        m.PREFIX_STATE, m.VIEW, m.PREFIX_VIEW = f"{d}/pstate", f"{d}/pc", f"{d}/pc/{APPS}/compatdata"
        m.STORE, m.KEEP_FREE, m.PC_KEEP_FREE = f"{d}/data/offline", 0, 0
        m.notify = lambda *a: self.notes.append(a)
        m.running_apps = lambda *a: self.running
        m.steam_running = lambda: self.steam
        m.systemctl = lambda *a, **k: type("R", (), {"returncode": 0, "stderr": ""})()
        self.notes, self.running, self.steam = [], set(), False
        self.clock = 1_700_000_000
        self.pc, self.store = d / "pc", d / "data/offline"
        self.hub = self.pc / "SteamLibrary/.omarchy-nas/offline"
        self.manifest(self.pc / APPS, 10, "Ten", 5)
        self.put(self.pc / APPS / "common/Ten/ten.exe", "v5")
        self.put(self.pc / "Games/Mod Game/speed.exe", "x")
        self.put(self.pc / "Games/Mod Game/scripts/a.ini", "a")
        self.shortcuts([(7, "Mod Game", '"/games/Games/Mod Game/speed.exe"'),
                        (8, "Emulated", '"/games/Emulation/tools/x.sh"')])
        self.heartbeat()
        self.c = m.Client({"NAS_ROOT": "/games", "NAS_SERVER": "desk.local"})
        self.c.refresh_catalog()

    def tearDown(self):
        self.tmp.cleanup()

    def put(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        self.clock += 10
        os.utime(path, (self.clock, self.clock))

    def manifest(self, folder, appid, name, build, flags=4):
        self.put(folder / f"appmanifest_{appid}.acf",
                 f'"AppState"\n{{\n\t"appid"\t\t"{appid}"\n\t"name"\t\t"{name}"\n\t"StateFlags"\t\t"{flags}"\n'
                 f'\t"installdir"\t\t"{name}"\n\t"SizeOnDisk"\t\t"100"\n\t"buildid"\t\t"{build}"\n}}\n')

    def shortcuts(self, items):
        path = self.pc / "SteamLibrary/.omarchy-nas/steam/shortcuts.vdf"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(vdf.binary_dumps({"shortcuts": {
            str(n): {"appid": a, "AppName": name, "Exe": exe} for n, (a, name, exe) in enumerate(items)}}))

    def heartbeat(self, running=(), age=0):
        self.m.save(f"{self.hub}/pc.json", {"time": time.time() - age, "running": list(running), "sizes": {}})

    def get(self, key):
        self.c.download(key)
        self.c.sync_game(key)

    def test_catalog_lists_steam_and_shortcut_games_only(self):
        self.manifest(self.pc / APPS, 1493710, "Proton Experimental", 1)
        self.c.refresh_catalog()
        shown = {g["name"] for g in self.c.status()["games"]}
        self.assertEqual(shown, {"Ten", "Mod Game"})

    def emulated(self):
        """A PS2 game with a texture pack, two SNES games, and their saves."""
        pc = self.pc / "Emulation"
        sector = lambda data: data.ljust(2048, b"\0")
        record = lambda name, at, size: bytes([33 + len(name) + 1, 0]) + at.to_bytes(4, "little") + bytes(4) + \
            size.to_bytes(4, "little") + bytes(18) + bytes([len(name)]) + name + b"\0"
        cnf = b"BOOT2 = cdrom0:\\SLUS_213.55;1\r\n"
        iso = pc / "roms/ps2/Midnight's Club.iso"
        self.put(iso, "")
        iso.write_bytes(bytes(16 * 2048) + sector(b"\1CD001" + bytes(150) + record(b"\0", 17, 2048)) +
                        sector(record(b"SYSTEM.CNF;1", 18, len(cnf))) + sector(cnf))
        self.put(pc / "storage/pcsx2/textures/SLUS-21355/a.dds", "tex")
        self.put(pc / "bios/ps2.bin", "bios")
        self.put(pc / "bios/eden/firmware", "big")
        self.put(pc / "saves/pcsx2/saves/Mcd001.ps2", "card1")
        self.put(pc / "saves/pcsx2/states/a.p2s", "state1")
        (pc / "saves/pcsx2/empty").mkdir()
        for name in ("Mario", "Metroid"):
            self.put(pc / f"roms/snes/{name}.zip", name)
        self.put(pc / "tools/launchers/retroarch.sh", "run")
        self.put(pc / "saves/retroarch/saves/Mario.srm", "m1")
        root = str(self.pc)
        path = self.hub.parent / "steam/shortcuts.vdf"
        launcher = f'"{root}/Emulation/tools/launchers/retroarch.sh" -L /snes.so'
        path.write_bytes(vdf.binary_dumps({"shortcuts": {
            "0": {"appid": 20, "AppName": "Midnight", "Exe": '"/home/x/.local/bin/omarchy-pcsx2"',
                  "LaunchOptions": f'-batch "{iso}"'},
            "1": {"appid": 21, "AppName": "Mario", "Exe": f'{launcher} "{root}/Emulation/roms/snes/Mario.zip"'},
            "2": {"appid": 22, "AppName": "Metroid", "Exe": f'{launcher} "{root}/Emulation/roms/snes/Metroid.zip"'},
            "3": {"appid": 23, "AppName": "Gone", "Exe": f'{launcher} "{root}/Emulation/roms/snes/Gone.zip"'}}}))
        server = self.m.Server({"NAS_ROOT": root})
        server.shortcuts = lambda: str(path)
        server.step()
        self.c.refresh_catalog()

    def take(self, key):
        """Download with whatever comes along, as the loop would."""
        self.c.download(key)
        for k in list(self.c.games):
            self.c.sync_game(k)

    def click(self, *lines):
        for n, line in enumerate(lines):
            self.put(Path(self.m.STATE) / f"queue/{self.clock}{n}", line)
        self.c.queue()

    def test_a_download_clicked_during_another_is_scheduled(self):
        done = threading.Event()
        self.c.reachable = True
        self.c.run_job("shortcut:7", done.wait, copying=True)
        self.click("remove steam:10", "download steam:10", "download shortcut:7")
        self.assertEqual({k: g["state"] for k, g in self.c.games.items()}, {"shortcut:7": "queued"})
        self.assertEqual(len(self.c.deferred), 2)  # the removal, and the download after it
        self.assertFalse(any(self.c.urgent(p) for p in self.c.deferred))
        done.set()
        self.c.worker.join()
        self.c.run_job("steam:10", threading.Event().wait)  # a removal, say
        self.click("download steam:10")
        self.assertNotIn("steam:10", self.c.games)

    def test_a_paused_download_resumes(self):
        self.c.reachable = True
        self.click("download steam:10", "cancel steam:10")
        self.assertEqual(self.c.games["steam:10"]["state"], "paused")
        self.assertIsNone(self.c.next_sync())
        self.click("download steam:10")
        self.assertEqual((self.c.games["steam:10"]["state"], self.c.next_sync()), ("queued", "steam:10"))

    def test_emulated_games_are_listed_one_by_one(self):
        self.emulated()
        shown = {g["name"]: (g["console"], g["size"]) for g in self.c.status()["games"] if g["console"]}
        self.assertEqual(set(shown), {"Midnight", "Mario", "Metroid"})
        self.assertEqual(shown["Mario"], ("Super Nintendo", 5))
        self.assertEqual(self.c.catalog["rom:20"]["folders"],
                         ["Emulation/roms/ps2/Midnight's Club.iso", "Emulation/storage/pcsx2/textures/SLUS-21355"])

    def test_one_emulated_game_brings_what_it_needs_and_nothing_else(self):
        self.emulated()
        self.take("rom:20")
        got = self.store / "Emulation"
        files = {str(p.relative_to(got)) for p in got.rglob("*") if p.is_file()}
        self.assertEqual(files, {"roms/ps2/Midnight's Club.iso", "storage/pcsx2/textures/SLUS-21355/a.dds", "bios/ps2.bin",
                                 "saves/pcsx2/saves/Mcd001.ps2", "saves/pcsx2/states/a.p2s"})
        self.assertTrue((got / "saves/pcsx2/empty").is_dir())
        self.c.bind()
        self.assertEqual(self.c.bound, [])  # at home it plays from the PC
        self.assertNotIn("PlayStation 2 saves", [g["name"] for g in self.c.status()["games"]])

    def test_emulator_saves_from_the_trip_reach_the_pc(self):
        self.emulated()
        self.take("rom:20")
        got, pc = self.store / "Emulation", self.pc / "Emulation"
        self.put(got / "saves/pcsx2/saves/Mcd001.ps2", "trip")
        self.put(got / "saves/pcsx2/states/new.p2s", "new")
        (got / "saves/pcsx2/states/a.p2s").unlink()
        self.put(got / "bios/ps2.bin", "changed by the emulator")
        self.heartbeat(running=["emu-pcsx2"])
        with self.assertRaises(self.m.Later):
            self.c.sync_game("emu:pcsx2")
        self.assertEqual((pc / "saves/pcsx2/saves/Mcd001.ps2").read_text(), "card1")
        self.heartbeat()
        self.c.sync_game("emu:pcsx2")
        self.assertEqual((pc / "saves/pcsx2/saves/Mcd001.ps2").read_text(), "trip")
        self.assertEqual((pc / "saves/pcsx2/states/new.p2s").read_text(), "new")
        self.assertFalse((pc / "saves/pcsx2/states/a.p2s").exists())
        self.assertEqual({p.read_text() for p in (pc / ".omarchy-nas-backups").rglob("*") if p.is_file()}, {"card1", "state1"})
        self.assertEqual((pc / "bios/ps2.bin").read_text(), "bios")
        self.assertEqual((got / "bios/ps2.bin").read_text(), "bios")

    def test_emulator_saves_changed_on_both_ask_first(self):
        self.emulated()
        self.take("rom:20")
        got, pc = self.store / "Emulation/saves/pcsx2", self.pc / "Emulation/saves/pcsx2"
        self.put(got / "saves/Mcd001.ps2", "trip")
        self.put(pc / "saves/Mcd001.ps2", "home")
        self.put(pc / "states/a.p2s", "state2")
        self.c.sync_game("emu:pcsx2")
        self.assertEqual((got / "states/a.p2s").read_text(), "state2")  # not in dispute
        self.assertEqual(((got / "saves/Mcd001.ps2").read_text(), (pc / "saves/Mcd001.ps2").read_text()), ("trip", "home"))
        entry = next(g for g in self.c.status()["games"] if g["key"] == "emu:pcsx2")
        self.assertTrue(entry["saves"]["pc"] and entry["saves"]["laptop"])
        with self.assertRaises(ValueError):
            self.c.remove("rom:20")
        self.assertTrue((self.store / "Emulation/roms/ps2/Midnight's Club.iso").exists())
        self.c.sync_sets("emu:pcsx2", "local")
        self.assertEqual((pc / "saves/Mcd001.ps2").read_text(), "trip")
        self.assertIsNone(self.c.games["emu:pcsx2"]["save_conflict"])

    def test_numbered_saves_are_one_unit(self):
        self.emulated()
        self.c.games["emu:ryujinx"] = {"kind": "emu", "appid": "emu-ryujinx", "name": "Switch", "folders": [], "ready": True}
        got, pc = self.store / "Emulation/saves/ryujinx", self.pc / "Emulation/saves/ryujinx"
        self.put(pc / "saves/0001/0/f", "a")
        self.c.sync_sets("emu:ryujinx")
        self.put(got / "saves/0002/0/f", "trip")
        self.put(pc / "saves/0001/0/f", "home")
        self.c.sync_sets("emu:ryujinx")
        self.assertTrue(self.c.games["emu:ryujinx"]["save_conflict"])
        self.assertFalse((pc / "saves/0002/0/f").exists())
        self.c.sync_sets("emu:ryujinx", "remote")
        self.assertEqual([p.read_text() for p in got.rglob("*") if p.is_file()], ["home"])

    def test_the_last_game_of_an_emulator_takes_its_files_along(self):
        self.emulated()
        self.take("rom:21")
        self.take("rom:22")
        self.put(self.store / "Emulation/saves/retroarch/saves/Metroid.srm", "trip")
        self.c.remove("rom:21")
        self.assertFalse((self.store / "Emulation/roms/snes/Mario.zip").exists())
        self.assertTrue((self.store / "Emulation/bios/ps2.bin").exists())
        self.c.remove("rom:22")
        self.assertFalse((self.store / "Emulation").exists())
        self.assertEqual((self.c.games, list(Path(self.m.STATE).glob("base/*"))), ({}, []))
        self.assertEqual((self.pc / "Emulation/saves/retroarch/saves/Metroid.srm").read_text(), "trip")
        self.assertTrue((self.pc / "Emulation/roms/snes/Mario.zip").exists())

    def test_running_emulators_are_seen_however_they_started(self):
        m = load("omarchy-nas-offline")
        for pid, (args, comm) in enumerate([(b"/run/omarchy-pcsx2-tmp/x/AppRun\0-batch", "AppRun"), (b"ld.so\0x", "rpcs3"), (b"vim\0", "vim")]):
            proc = self.dir / f"proc/{pid}"
            proc.mkdir(parents=True)
            (proc / "cmdline").write_bytes(args)
            (proc / "comm").write_text(comm + "\n")
        self.assertEqual(m.running_apps(str(self.dir / "proc")), {"emu-pcsx2", "emu-rpcs3"})

    def test_speed_and_time_left_follow_the_last_seconds(self):
        with mock.patch.object(self.m.time, "monotonic") as clock:
            def at(now, done, start=1):
                clock.return_value = now
                return self.c.pace(start, done, 1000)
            self.assertEqual(at(0, 0), (0, None))
            self.assertEqual(at(10, 100), (10, 90))
            self.assertEqual([at(20 + n, 100) for n in range(0, 30, 5)][-1], (0, None))
            self.assertEqual(at(60, 500, start=2), (0, None))

    def test_download_then_play_from_the_laptop(self):
        self.get("steam:10")
        self.assertEqual((self.store / APPS / "common/Ten/ten.exe").read_text(), "v5")
        self.assertEqual(self.c.games["steam:10"]["state"], "synced")
        self.c.bind()
        self.assertEqual(self.c.bound, [f"{APPS}/common/Ten"])
        self.manifest(self.pc / APPS, 10, "Ten", 6)
        self.c.bind()
        self.assertEqual(self.c.bound, [])

    def test_update_from_the_trip_reaches_the_pc(self):
        self.get("steam:10")
        self.put(self.store / APPS / "common/Ten/ten.exe", "v7")
        self.manifest(self.store / APPS, 10, "Ten", 7)
        self.put(self.pc / APPS / "common/Ten/ten.exe", "v6")
        self.manifest(self.pc / APPS, 10, "Ten", 6)
        self.c.sync_game("steam:10")
        self.assertEqual((self.pc / APPS / "common/Ten/ten.exe").read_text(), "v7")
        server = self.m.Server({"NAS_ROOT": str(self.pc)})
        self.steam = True
        server.apply_manifests()
        self.assertEqual(self.m.manifest(f"{self.pc}/{APPS}/appmanifest_10.acf")["build"], 6)
        self.steam = False
        server.apply_manifests()
        self.assertEqual(self.m.manifest(f"{self.pc}/{APPS}/appmanifest_10.acf")["build"], 7)
        self.c.sync_game("steam:10")
        self.c.bind()
        self.assertEqual(self.c.bound, [f"{APPS}/common/Ten"])

    def test_update_from_the_pc_reaches_the_laptop(self):
        self.get("steam:10")
        self.put(self.pc / APPS / "common/Ten/ten.exe", "v6")
        self.manifest(self.pc / APPS, 10, "Ten", 6)
        self.c.sync_game("steam:10")
        self.assertEqual((self.store / APPS / "common/Ten/ten.exe").read_text(), "v6")
        self.assertEqual(self.m.manifest(f"{self.store}/{APPS}/appmanifest_10.acf")["build"], 6)

    def test_half_updated_laptop_copy_is_not_pushed(self):
        self.get("steam:10")
        self.put(self.store / APPS / "common/Ten/ten.exe", "half")
        self.manifest(self.store / APPS, 10, "Ten", 7, flags=1026)
        self.c.sync_game("steam:10")
        self.assertEqual((self.pc / APPS / "common/Ten/ten.exe").read_text(), "v5")
        self.assertEqual((self.store / APPS / "common/Ten/ten.exe").read_text(), "v5")

    def test_nothing_is_pushed_while_the_pc_plays_or_is_silent(self):
        self.get("shortcut:7")
        self.put(self.store / "Games/Mod Game/scripts/a.ini", "laptop")
        for beat in ({"running": ["7"]}, {"age": 999}):
            self.heartbeat(**beat)
            with self.assertRaises(self.m.Later):
                self.c.sync_game("shortcut:7")
            self.assertEqual((self.pc / "Games/Mod Game/scripts/a.ini").read_text(), "a")

    def test_mod_conflict_waits_then_keeps_the_choice_and_a_backup(self):
        self.get("shortcut:7")
        self.put(self.store / "Games/Mod Game/scripts/a.ini", "laptop")
        self.put(self.pc / "Games/Mod Game/scripts/a.ini", "pc!")
        self.c.sync_game("shortcut:7")
        self.assertEqual(self.c.games["shortcut:7"]["state"], "conflict")
        self.assertEqual((self.pc / "Games/Mod Game/scripts/a.ini").read_text(), "pc!")
        self.c.sync_game("shortcut:7", "local")
        self.assertEqual((self.pc / "Games/Mod Game/scripts/a.ini").read_text(), "laptop")
        saved = list((self.pc / "Games/.omarchy-nas-backups").rglob("a.ini"))
        self.assertEqual([p.read_text() for p in saved], ["pc!"])

    def test_remove_deletes_only_the_copy(self):
        self.get("shortcut:7")
        self.c.remove("shortcut:7")
        self.assertFalse((self.store / "Games/Mod Game").exists())
        self.assertTrue((self.pc / "Games/Mod Game/speed.exe").exists())
        self.assertNotIn("shortcut:7", self.c.games)

    def test_remove_refuses_unsynced_changes_and_odd_paths(self):
        self.get("shortcut:7")
        self.put(self.store / "Games/Mod Game/scripts/a.ini", "laptop")
        self.put(self.pc / "Games/Mod Game/scripts/a.ini", "pc!")
        with self.assertRaises(ValueError):
            self.c.remove("shortcut:7")
        self.assertTrue((self.store / "Games/Mod Game/speed.exe").exists())
        for bad in ("", "Games", "Games/", "Games/..", "Games/a/b", f"{APPS}/common", f"{APPS}/common/.."):
            with self.assertRaises(ValueError):
                self.c.delete_copy(bad)
        os.symlink(self.pc / "Games/Mod Game", self.store / "Games/Link")
        with self.assertRaises(ValueError):
            self.c.delete_copy("Games/Link")

    def test_deletion_is_repeated_only_when_asked(self):
        self.get("shortcut:7")
        (self.store / "Games/Mod Game/scripts/a.ini").unlink()
        self.c.sync_game("shortcut:7")
        self.assertTrue((self.pc / "Games/Mod Game/scripts/a.ini").exists())
        self.assertEqual(self.c.games["shortcut:7"]["deleted"], [1, 0])
        self.c.deletions("shortcut:7", "apply")
        self.assertFalse((self.pc / "Games/Mod Game/scripts/a.ini").exists())
        self.assertEqual(self.c.games["shortcut:7"]["deleted"], [0, 0])

    def test_shortcut_saves_round_trip_and_conflict(self):
        self.get("shortcut:7")
        lap = Path(self.m.saves_dir(self.m.STEAM, "7"))
        pcsteam = f"{self.dir}/pcsteam"
        pc = Path(self.m.saves_dir(pcsteam, "7"))
        server = self.m.Server({"NAS_ROOT": str(self.pc)})

        def on_pc():
            mine, self.m.STEAM = self.m.STEAM, pcsteam
            try:
                server.exchange_saves("7")
            finally:
                self.m.STEAM = mine
        self.put(pc / "Documents/save", "one")
        lap.mkdir(parents=True)
        on_pc()
        self.c.sync_saves("shortcut:7")
        self.assertEqual((lap / "Documents/save").read_text(), "one")
        self.put(lap / "Documents/save", "trip")
        self.c.sync_saves("shortcut:7")
        on_pc()
        self.assertEqual((pc / "Documents/save").read_text(), "trip")
        self.c.sync_saves("shortcut:7")
        # Played on both; and on the PC after the laptop had already sent.
        self.put(lap / "Documents/save", "laptop 2")
        self.c.sync_saves("shortcut:7")
        self.put(pc / "Documents/save", "pc 2")
        on_pc()
        self.assertEqual((pc / "Documents/save").read_text(), "pc 2")
        self.c.sync_saves("shortcut:7")
        self.assertTrue(self.c.games["shortcut:7"]["save_conflict"])
        self.assertEqual((lap / "Documents/save").read_text(), "laptop 2")
        self.c.sync_saves("shortcut:7", "remote")
        self.assertEqual((lap / "Documents/save").read_text(), "pc 2")
        self.assertFalse(self.c.games["shortcut:7"]["save_conflict"])
        kept = [p.read_text() for p in (self.dir / "data/backups").rglob("save")]
        self.assertIn("laptop 2", kept)

    def gta(self):
        """GTA VI in the catalog, and a function that runs the PC's half."""
        self.shortcuts([(4221280919 - 2 ** 32, "GTA", '"/home/u/.local/bin/vodka-gta6"')])
        self.put(self.pc / "Games/Grand Theft Auto VI/game/g.exe", "g")
        self.put(self.pc / "Launchers/vodka/vodka.exe", "v")
        self.c.refresh_catalog()
        self.get("shortcut:4221280919")
        server = self.m.Server({"NAS_ROOT": str(self.pc)})

        def on_pc():
            mine, self.m.HOME = self.m.HOME, f"{self.dir}/pchome"
            try:
                server.exchange_saves("4221280919")
            finally:
                self.m.HOME = mine
        self.m.HOME = f"{self.dir}/laphome"
        tail = ".local/share/vodka/data/7952987A"
        return self.dir / "pchome" / tail, self.dir / "laphome" / tail, on_pc

    def test_a_download_waits_for_its_saves(self):
        # The PC hears about the game when the download starts, not at its end.
        self.c.download("shortcut:7")
        self.assertEqual([g["appid"] for g in self.m.load(f"{self.hub}/laptop.json", {})["games"]], ["7"])
        with self.assertRaises(self.m.Later):
            self.c.saves_ready("7")
        self.heartbeat(age=3600)  # its service is not running: nothing to wait for
        self.c.saves_ready("7")
        self.heartbeat()
        (self.hub / "saves/7/pc").mkdir(parents=True)
        self.c.saves_ready("7")

    def test_gta_brings_its_launcher_and_rotating_saves(self):
        pc, lap, on_pc = self.gta()
        key = "shortcut:4221280919"
        self.assertTrue((self.store / "Launchers/vodka/vodka.exe").exists())
        self.put(pc / "saves/s/v39/0", "39")
        self.put(pc / "settings.ini", "desktop graphics")
        on_pc()
        self.c.sync_saves(key)
        self.assertEqual((lap / "saves/s/v39/0").read_text(), "39")
        self.assertFalse((lap / "settings.ini").exists())
        # A session on the laptop writes v40 and removes v39.
        self.put(lap / "saves/s/v40/0", "40")
        (lap / "saves/s/v39/0").unlink()
        self.c.sync_saves(key)
        on_pc()
        self.c.sync_saves(key)
        self.assertEqual([p.parent.name for p in (pc / "saves").rglob("0")], ["v40"])
        self.assertEqual((pc / "settings.ini").read_text(), "desktop graphics")
        # One session on each PC, no file in common: still a conflict.
        self.put(lap / "saves/s/v41/0", "laptop")
        self.put(pc / "saves/s/v42/0", "pc")
        on_pc()
        self.c.sync_saves(key)
        self.assertTrue(self.c.games[key]["save_conflict"])
        self.assertFalse((lap / "saves/s/v42").exists())
        self.c.sync_saves(key, "local")
        on_pc()
        self.c.sync_saves(key)
        self.assertEqual(sorted(p.parent.name for p in (pc / "saves").rglob("0")), ["v40", "v41"])
        self.assertFalse(self.c.games[key]["save_conflict"])
        self.assertIn("pc", [p.read_text() for p in (self.dir / "state/backups").rglob("0")])

    def test_vanished_saves_are_not_repeated(self):
        pc, lap, on_pc = self.gta()
        self.put(pc / "saves/s/v1/0", "1")
        on_pc()
        self.c.sync_saves("shortcut:4221280919")
        (lap / "saves/s/v1/0").unlink()
        with self.assertRaises(ValueError):
            self.c.sync_saves("shortcut:4221280919")
        on_pc()
        self.assertTrue((pc / "saves/s/v1/0").exists())

    def test_gta_started_outside_steam_counts_as_running(self):
        m = load("omarchy-nas-offline")
        proc = self.dir / "proc/5"
        self.put(proc / "cmdline", "Z:\\vodka\\vodka.exe\0run\0x.exe\0--execute\0")
        self.assertEqual(m.running_apps(str(proc.parent)), {"4221280919"})

    def test_travel_switch_by_hand_does_not_wait(self):
        calls = []
        self.m.systemctl = lambda *a, **k: calls.append((a, self.c.status()["switching"])) or type(
            "R", (), {"returncode": 0, "stderr": ""})()
        self.assertTrue(self.c.command("travel on"))
        self.assertEqual(calls, [(("start", "omarchy-nas-travel.service"), True)])
        self.assertEqual((self.c.mode["mode"], self.c.mode["forced"]), ("travel", True))
        self.assertFalse(self.c.status()["switching"])
        self.assertTrue(self.c.command("travel off"))
        self.assertEqual(self.c.mode["mode"], "home")
        self.running = {"10"}
        with self.assertRaises(self.m.Later):
            self.c.command("travel on")
        self.assertFalse(self.c.status()["switching"])

    def test_prefix_choice_replaces_whole_and_backs_up(self):
        lap = self.dir / "data/compatdata/10/pfx"
        pc = self.pc / APPS / "compatdata/10/pfx"
        for side, text in ((lap, "laptop"), (pc, "pc")):
            self.put(side / "drive_c/users/steamuser/save", text)
            self.put(side / f"drive_c/users/steamuser/only-{text}", text)
            self.put(side / "user.reg", text)
        self.put(self.dir / "pstate/10.conflict", "1 2\n")
        self.c.resolve_prefix("10", "laptop")
        self.assertEqual((pc / "drive_c/users/steamuser/save").read_text(), "laptop")
        self.assertFalse((pc / "drive_c/users/steamuser/only-pc").exists())
        self.assertEqual([p.read_text() for p in (self.dir / "data/backups").rglob("only-pc")], ["pc"])
        self.assertFalse((self.dir / "pstate/10.conflict").exists())

    def test_game_installed_away_moves_to_steams_own_library(self):
        self.get("steam:10")
        self.manifest(self.store / APPS, 99, "New", 1)
        self.put(self.store / APPS / "common/New/new.exe", "n")
        (self.dir / "lapsteam/steamapps/common").mkdir(parents=True)
        self.c.keep_new_games()
        self.assertTrue((self.dir / "lapsteam/steamapps/common/New/new.exe").exists())
        self.assertTrue((self.store / APPS / "common/Ten/ten.exe").exists())
        self.assertIn("laptop:99", self.c.laptop_only())
        server = self.m.Server({"NAS_ROOT": str(self.pc)})
        self.steam = True  # Steam open on the PC does not hold back a new game
        self.m.Client.stop_steam = lambda c: False
        sleep, self.m.time.sleep = self.m.time.sleep, lambda s: server.apply_manifests()
        try:
            self.c.copy_to_pc("laptop:99")
        finally:
            self.m.time.sleep = sleep
        self.assertTrue((self.pc / APPS / "appmanifest_99.acf").exists())
        self.assertEqual((self.pc / APPS / "common/New/new.exe").read_text(), "n")
        self.assertTrue((self.store / APPS / "common/New/new.exe").exists())
        self.assertIn("steam:99", self.c.games)

    def test_decide(self):
        def d(mode="home", reachable=False, home=False, network=True, playing=False, waited=999, forced=False, left=False):
            return self.m.decide(mode, reachable, home, network, playing, waited, forced, left)
        self.assertEqual(d(), "on")
        self.assertIsNone(d(waited=5))
        self.assertIsNone(d(network=False, waited=60))
        self.assertEqual(d(network=False), "on")
        self.assertEqual(d(home=True), "ask")
        self.assertEqual(d(playing=True), "close-game")
        self.assertIsNone(d(reachable=True))
        self.assertEqual(d("travel", reachable=True), "off")
        self.assertIsNone(d("travel", reachable=True, playing=True))
        self.assertIsNone(d("travel", reachable=True, forced=True))
        self.assertEqual(d("travel", reachable=True, forced=True, left=True), "off")
        self.assertIsNone(d("travel"))


class CacheSpace(unittest.TestCase):
    def test_ballast_leaves_room_for_the_ssd_and_downloads(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "conf"
            conf.write_text(f"NAS_ROLE=client\nNAS_USER={os.environ.get('USER') or os.getlogin()}\n")
            os.environ["OMARCHY_NAS_CONF"] = str(conf)
            try:
                m = load("omarchy-nas-offline-root")
            finally:
                del os.environ["OMARCHY_NAS_CONF"]
        gb = m.GB
        # 400 GB cache disk holding 150, SSD with 460 free: the cache may grow.
        self.assertEqual(m.ballast_target(400 * gb, 250 * gb, 0, 460 * gb, 0), 0)
        # 100 free: it may grow by 50 at most, to 200.
        self.assertEqual(m.ballast_target(400 * gb, 250 * gb, 0, 100 * gb, 0) // gb, 160)
        # A 120 GB download with 100 free: the cache must shrink to 80.
        self.assertEqual(m.ballast_target(400 * gb, 250 * gb, 0, 100 * gb, 120 * gb) // gb, 280)
        # Never so much that cachefilesd has nothing left to work with.
        self.assertLessEqual(m.ballast_target(400 * gb, 250 * gb, 0, 0, 900 * gb), 0.88 * 400 * gb)


if __name__ == "__main__":
    unittest.main()
