import importlib.machinery
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).parents[1] / "components/steam"
LOADER = importlib.machinery.SourceFileLoader("match_resolution", str(ROOT / "match-resolution"))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
MATCH = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = MATCH
LOADER.exec_module(MATCH)

try:
    import vdf  # noqa: F401  other tests need the real one
except ImportError:
    sys.modules["vdf"] = mock.Mock()
OPTIONS_SPEC = importlib.util.spec_from_file_location(
    "launch_options", ROOT / "configure_launch_options.py"
)
OPTIONS = importlib.util.module_from_spec(OPTIONS_SPEC)
OPTIONS_SPEC.loader.exec_module(OPTIONS)

FORZA = MATCH.GAMES["1551360"]
FORZA_XML = (
    '<UserConfigSelections>\r\n'
    '<ResolutionWidth value="2560"/>\r\n'
    '<ResolutionHeight value="1440"/>\r\n'
    '<Fullscreen value="1"/>\r\n'
    '</UserConfigSelections>\r\n'
)


class MonitorTests(unittest.TestCase):
    def test_uses_focused_monitor(self):
        monitors = [
            {"width": 3440, "height": 1440, "focused": False},
            {"width": 3840, "height": 2160, "focused": True},
        ]
        self.assertEqual(MATCH.monitor_size(monitors), (3840, 2160))

    def test_pinned_monitor_wins_over_the_focused_one(self):
        monitors = [
            {"width": 1920, "height": 1080, "focused": True, "description": "BNQ BenQ GW2485TC 1"},
            {"width": 3440, "height": 1440, "focused": False, "description": FORZA.monitor + " 303"},
        ]
        self.assertEqual(MATCH.monitor_size(monitors, FORZA.monitor), (3440, 1440))
        self.assertEqual(MATCH.monitor_size(monitors[:1], FORZA.monitor), (1920, 1080))

    def test_rotated_monitor_swaps_dimensions(self):
        monitors = [{"width": 2560, "height": 1440, "focused": True, "transform": 1}]
        self.assertEqual(MATCH.monitor_size(monitors), (1440, 2560))


class ForzaConfigTests(unittest.TestCase):
    def test_rewrites_resolution_and_keeps_crlf(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root, "UserConfigSelections")
            path.write_bytes(FORZA_XML.encode())
            self.assertTrue(MATCH.update_config(path, FORZA, 3840, 2160))
            data = path.read_bytes().decode()
        self.assertIn('<ResolutionWidth value="3840"/>\r\n', data)
        self.assertIn('<ResolutionHeight value="2160"/>\r\n', data)
        self.assertIn('<Fullscreen value="1"/>', data)

    def test_unchanged_resolution_is_not_rewritten(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root, "UserConfigSelections")
            path.write_bytes(FORZA_XML.encode())
            self.assertFalse(MATCH.update_config(path, FORZA, 2560, 1440))

    def test_missing_setting_is_an_error(self):
        with self.assertRaises(ValueError):
            MATCH.apply_resolution("<Other/>", FORZA, 3840, 2160)

    def test_sync_uses_steam_environment(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root, "pfx", FORZA.prefix_path)
            path.parent.mkdir(parents=True)
            path.write_bytes(FORZA_XML.encode())
            env = {"SteamAppId": "1551360", "STEAM_COMPAT_DATA_PATH": root}
            with mock.patch.object(
                MATCH, "read_monitors",
                return_value=[{"width": 3840, "height": 2160, "focused": True}],
            ), mock.patch.object(MATCH, "log"):
                MATCH.sync(env)
            self.assertIn('value="3840"', path.read_text())

    def test_launch_continues_when_sync_fails(self):
        with mock.patch.object(MATCH, "sync", side_effect=RuntimeError("boom")), \
             mock.patch.object(MATCH, "log"), \
             mock.patch.object(MATCH.os, "execvp") as execvp:
            MATCH.main(["game", "--flag"])
        execvp.assert_called_once_with("game", ["game", "--flag"])


CYBERPUNK = MATCH.GAMES["1091500"]
CYBERPUNK_JSON = """{
    "data": [{
        "group_name": "/video/display",
        "options": [
            {
                "name": "WindowMode",
                "type": "string_list",
                "is_dynamic": true,
                "value": "Fullscreen",
                "index": 2
            },
            {
                "name": "Resolution",
                "type": "string_list",
                "is_dynamic": true,
                "value": "1920x1080",
                "index": 15
            },
            {
                "name": "PhotoModeResolution",
                "type": "string_list",
                "value": "1920x1080"
            }
        ]
    }]
}
"""


class CyberpunkConfigTests(unittest.TestCase):
    def test_rewrites_only_the_display_resolution(self):
        text = MATCH.apply_resolution(CYBERPUNK_JSON, CYBERPUNK, 3440, 1440)
        self.assertIn('"value": "3440x1440",\n                "index": 15', text)
        self.assertIn('"name": "PhotoModeResolution",\n                "type": "string_list",\n'
                      '                "value": "1920x1080"', text)
        self.assertIn('"value": "Fullscreen"', text)

    def test_unchanged_resolution_is_not_rewritten(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root, "UserSettings.json")
            path.write_text(CYBERPUNK_JSON)
            self.assertFalse(MATCH.update_config(path, CYBERPUNK, 1920, 1080))


class FifaModRepairTests(unittest.TestCase):
    def run_repair(self, root, *folders, appid="2610707543"):
        compat = Path(root, appid)
        mod_data = compat / "pfx/dosdevices/d:/FIFA 23/FIFAModData"
        mod_data.mkdir(parents=True)
        (mod_data / "Mods.json").write_text("{}")
        for folder in folders:
            (mod_data / folder).mkdir()
        env = {"SteamAppId": "0", "STEAM_COMPAT_DATA_PATH": str(compat)}
        with mock.patch.object(MATCH, "log"):
            MATCH.repair_fifa_mods(env)
        return mod_data

    def test_stale_mod_list_is_set_aside(self):
        with tempfile.TemporaryDirectory() as root:
            mod_data = self.run_repair(root)
            self.assertFalse((mod_data / "Mods.json").exists())
            self.assertTrue((mod_data / "Mods.json.stale").exists())

    def test_installed_mods_are_kept(self):
        with tempfile.TemporaryDirectory() as root:
            mod_data = self.run_repair(root, "Patch", "Data")
            self.assertTrue((mod_data / "Mods.json").exists())

    def test_other_games_are_ignored(self):
        with tempfile.TemporaryDirectory() as root:
            mod_data = self.run_repair(root, appid="1551360")
            self.assertTrue((mod_data / "Mods.json").exists())

    def test_launch_continues_when_repair_fails(self):
        with mock.patch.object(MATCH, "sync"), mock.patch.object(MATCH, "log"), \
             mock.patch.object(MATCH, "repair_fifa_mods", side_effect=OSError("boom")), \
             mock.patch.object(MATCH.os, "execvp") as execvp:
            MATCH.main(["game"])
        execvp.assert_called_once_with("game", ["game"])


FIFA = MATCH.GAMES["2610707543"]
FIFA_FILES = {
    FIFA.prefix_path: '{\r\n  "ResolutionHeight": 1440,\r\n  "ResolutionWidth": 3440,\r\n  "FullScreen": true\r\n}',
    FIFA.other_paths[0]: "\ufeffRESOLUTIONHEIGHT = 1440\r\nRESOLUTIONWIDTH = 3440\r\nDYNAMIC_RESOLUTION = 0\r\n",
    FIFA.other_paths[1]: "ResolutionWidth = 3440  \t\nResolutionHeight = 1440\t\nDynamicResolution =  0\t\n",
}


class FifaConfigTests(unittest.TestCase):
    def sync(self, root, files):
        prefix = Path(root, "2610707543")
        for name, text in files.items():
            path = prefix / "pfx" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(text.encode())
            path.chmod(0o664)
        # Steam gives shortcuts SteamAppId=0; the prefix folder has the id.
        env = {"SteamAppId": "0", "STEAM_COMPAT_DATA_PATH": str(prefix)}
        with mock.patch.object(
            MATCH, "read_monitors",
            return_value=[{"width": 2560, "height": 1600, "focused": True}],
        ), mock.patch.object(MATCH, "log"):
            MATCH.sync(env)
        return {name: prefix / "pfx" / name for name in files}

    def test_all_three_files_change_and_nothing_else(self):
        with tempfile.TemporaryDirectory() as root:
            for name, path in self.sync(root, FIFA_FILES).items():
                want = FIFA_FILES[name].replace("3440", "2560").replace("1440", "1600")
                self.assertEqual(path.read_bytes().decode(), want)
                self.assertEqual(path.stat().st_mode & 0o777, 0o664)

    def test_a_file_without_the_setting_does_not_stop_the_others(self):
        files = dict(FIFA_FILES)
        files[FIFA.prefix_path] = "{}"
        with tempfile.TemporaryDirectory() as root:
            paths = self.sync(root, files)
            self.assertEqual(paths[FIFA.prefix_path].read_text(), "{}")
            self.assertIn("2560", paths[FIFA.other_paths[0]].read_text())


AC = MATCH.GAMES["244210"]
AC_INI = "[ASSETTOCORSA]\r\nWIDTH=5\r\n\r\n[VIDEO]\r\nFULLSCREEN=1\r\nHEIGHT=1440\r\nWIDTH=3440\r\n\r\n[X]\r\nHEIGHT=7\r\n"
ACC = MATCH.GAMES["805550"]
ACC_JSON = """{
\t"graphicOptions":
\t{
\t\t"resolution":
\t\t{
\t\t\t"x": 3440,
\t\t\t"y": 1440
\t\t},
\t\t"mirrorsResolution": 1
\t}
}"""


class AssettoConfigTests(unittest.TestCase):
    def test_only_the_video_section_changes(self):
        want = AC_INI.replace("HEIGHT=1440", "HEIGHT=1080").replace("WIDTH=3440", "WIDTH=1920")
        self.assertEqual(MATCH.apply_resolution(AC_INI, AC, 1920, 1080), want)

    def test_competizione_menu_settings(self):
        want = ACC_JSON.replace("3440", "1920").replace("1440", "1080")
        self.assertEqual(MATCH.apply_resolution(ACC_JSON, ACC, 1920, 1080), want)


class LaunchOptionTests(unittest.TestCase):
    wrapper = "/home/u/.local/bin/omarchy-match-resolution"

    def test_empty_options(self):
        self.assertEqual(OPTIONS.with_wrapper("", self.wrapper), f"{self.wrapper} %command%")

    def test_existing_command_options_are_kept(self):
        self.assertEqual(
            OPTIONS.with_wrapper("PROTON_LOG=1 %command% -dx12", self.wrapper),
            f"PROTON_LOG=1 {self.wrapper} %command% -dx12",
        )

    def test_game_arguments_without_command(self):
        self.assertEqual(
            OPTIONS.with_wrapper("-skipintro", self.wrapper),
            f"{self.wrapper} %command% -skipintro",
        )

    def test_is_idempotent(self):
        once = OPTIONS.with_wrapper("", self.wrapper)
        self.assertEqual(OPTIONS.with_wrapper(once, self.wrapper), once)

    def test_cyberpunk_skips_the_launcher(self):
        local = {}
        OPTIONS.configure(local, self.wrapper, ["1091500"])
        apps = local["UserLocalConfigStore"]["Software"]["Valve"]["Steam"]["apps"]
        options = apps["1091500"]["LaunchOptions"]
        self.assertEqual(options, f"{self.wrapper} %command% --launcher-skip")
        self.assertEqual(OPTIONS.configure(local, self.wrapper, ["1091500"]), [])

    def test_shortcut_options(self):
        signed = 2610707543 - 2**32
        data = {"shortcuts": {
            "0": {"appid": signed, "LaunchOptions": 'A="$A:/x" %command% -launch'},
            "1": {"appid": 5, "LaunchOptions": ""},
        }}
        self.assertEqual(OPTIONS.configure_shortcuts(data, self.wrapper, {"2610707543"}), ["2610707543"])
        self.assertEqual(data["shortcuts"]["0"]["LaunchOptions"], f'A="$A:/x" {self.wrapper} %command% -launch')
        self.assertEqual(data["shortcuts"]["1"]["LaunchOptions"], "")
        self.assertEqual(OPTIONS.configure_shortcuts(data, self.wrapper, {"2610707543"}), [])

    def test_configure_only_managed_apps(self):
        local = {}
        changed = OPTIONS.configure(local, self.wrapper, ["1551360"])
        apps = local["UserLocalConfigStore"]["Software"]["Valve"]["Steam"]["apps"]
        self.assertEqual(changed, ["1551360"])
        self.assertEqual(list(apps), ["1551360"])


if __name__ == "__main__":
    unittest.main()
