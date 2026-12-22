import importlib.machinery
import importlib.util
import io
import json
import os
import tempfile
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock
import unittest

HELPER = Path(__file__).parents[1] / "components/thinq-ac/omarchy-thinq"


def load_helper():
    loader = importlib.machinery.SourceFileLoader("omarchy_thinq", str(HELPER))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


thinq = load_helper()

CFG = {"token": "thinqpat_abcdefghij123", "country": "BR", "deviceId": "dev-1",
       "clientId": "omarchy-thinq-test", "name": "Quarto"}


def rng(lo, hi, step=1, w=True):
    return {"type": "range", "mode": ["r", "w"] if w else ["r"],
            "value": {"r": {"min": lo, "max": hi, "step": step}, "w": {"min": lo, "max": hi, "step": step}}}


def enum(values):
    return {"type": "enum", "mode": ["r", "w"], "value": {"r": values, "w": values}}


# Shaped like a ThinQ Connect AC profile: temperatures per unit, with a cool
# target and a heat target but no plain targetTemperature.
PROFILE = {
    "property": {
        "airConJobMode": {"currentJobMode": enum(["COOL", "AIR_DRY", "FAN", "AUTO", "HEAT"])},
        "operation": {"airConOperationMode": enum(["POWER_ON", "POWER_OFF"])},
        "airFlow": {"windStrength": enum(["LOW", "MID", "HIGH", "AUTO"])},
        "powerSave": {"powerSaveEnabled": {"type": "boolean", "mode": ["r", "w"], "value": {"r": [False, True], "w": [False, True]}}},
        "windDirection": {"rotateUpDown": {"type": "boolean", "mode": ["r", "w"], "value": {"r": [True, False], "w": [True, False]}}},
        "temperatureInUnits": [
            {"unit": "C", "currentTemperature": {"type": "number", "mode": ["r"]},
             "coolTargetTemperature": rng(18, 30), "heatTargetTemperature": rng(16, 30),
             "autoTargetTemperature": rng(18, 30, 0.5)},
            {"unit": "F", "currentTemperature": {"type": "number", "mode": ["r"]},
             "coolTargetTemperature": rng(64, 86)},
        ],
    }
}

STATE = {
    "airConJobMode": {"currentJobMode": "COOL"},
    "operation": {"airConOperationMode": "POWER_ON"},
    "airFlow": {"windStrength": "MID"},
    "powerSave": {"powerSaveEnabled": False},
    "windDirection": {"rotateUpDown": True},
    "temperatureInUnits": [
        {"unit": "C", "currentTemperature": 26.5, "coolTargetTemperature": 22, "heatTargetTemperature": 24},
        {"unit": "F", "currentTemperature": 80, "coolTargetTemperature": 72},
    ],
}


class SummaryTest(unittest.TestCase):
    def test_summary_picks_the_target_for_the_mode(self):
        s = thinq.summarize(CFG, PROFILE, STATE)
        self.assertEqual(s["name"], "Quarto")
        self.assertTrue(s["power"])
        self.assertEqual(s["mode"], "COOL")
        self.assertEqual(s["modes"], ["COOL", "AIR_DRY", "FAN", "AUTO", "HEAT"])
        self.assertEqual((s["fan"], s["fans"]), ("MID", ["LOW", "MID", "HIGH", "AUTO"]))
        self.assertEqual((s["current"], s["target"], s["min"], s["max"]), (26.5, 22, 18, 30))
        self.assertEqual(s["unit"], "C")
        self.assertEqual((s["eco"], s["swing"]), (False, True))

        heat = dict(STATE, airConJobMode={"currentJobMode": "HEAT"})
        self.assertEqual(thinq.summarize(CFG, PROFILE, heat)["target"], 24)

    def test_older_temperature_resource(self):
        profile = {"property": {"temperature": {"targetTemperature": rng(18, 30), "unit": "C"}}}
        state = {"temperature": {"currentTemperature": 25, "targetTemperature": 21, "unit": "C"}}
        s = thinq.summarize(CFG, profile, state)
        self.assertEqual((s["current"], s["target"]), (25, 21))
        # No powerSave or windDirection in the profile: the card hides those switches.
        self.assertEqual((s["eco"], s["swing"]), (None, None))

    def test_untrusted_values_are_dropped(self):
        profile = json.loads(json.dumps(PROFILE))
        profile["property"]["airConJobMode"]["currentJobMode"] = enum(["COOL", "<img src=x>", "a" * 80])
        state = dict(STATE, airFlow={"windStrength": "<b>x</b>"},
                     temperatureInUnits=[{"unit": "C", "currentTemperature": "hot", "coolTargetTemperature": 1e9}])
        cfg = dict(CFG, name='<img src="https://example.invalid/t">Sala')
        s = thinq.summarize(cfg, profile, state)
        self.assertEqual(s["modes"], ["COOL"])
        self.assertEqual(s["fan"], "")
        self.assertIsNone(s["current"])
        self.assertIsNone(s["target"])
        self.assertNotIn("<", s["name"])
        self.assertNotIn('"', s["name"])


class PayloadTest(unittest.TestCase):
    def payload(self, what, value, state=STATE):
        return thinq.control_payload(CFG, PROFILE, state, what, value)

    def test_power(self):
        self.assertEqual(self.payload("power", "off"), {"operation": {"airConOperationMode": "POWER_OFF"}})
        self.assertEqual(self.payload("power", "toggle"), {"operation": {"airConOperationMode": "POWER_OFF"}})
        off = dict(STATE, operation={"airConOperationMode": "POWER_OFF"})
        self.assertEqual(self.payload("power", "toggle", off), {"operation": {"airConOperationMode": "POWER_ON"}})

    def test_switches(self):
        self.assertEqual(self.payload("eco", "on"), {"powerSave": {"powerSaveEnabled": True}})
        self.assertEqual(self.payload("eco", "toggle"), {"powerSave": {"powerSaveEnabled": True}})
        self.assertEqual(self.payload("swing", "toggle"), {"windDirection": {"rotateUpDown": False}})
        self.assertEqual(self.payload("swing", "on"), {"windDirection": {"rotateUpDown": True}})
        with self.assertRaises(thinq.ThinQError):
            self.payload("swing", "maybe")
        bare = {"property": {k: v for k, v in PROFILE["property"].items() if k != "powerSave"}}
        with self.assertRaises(thinq.ThinQError):
            thinq.control_payload(CFG, bare, STATE, "eco", "on")

    def test_mode_and_fan_are_checked_against_the_profile(self):
        self.assertEqual(self.payload("mode", "HEAT"), {"airConJobMode": {"currentJobMode": "HEAT"}})
        self.assertEqual(self.payload("fan", "HIGH"), {"airFlow": {"windStrength": "HIGH"}})
        with self.assertRaises(thinq.ThinQError):
            self.payload("mode", "TURBO")
        with self.assertRaises(thinq.ThinQError):
            self.payload("fan", "MAX; rm -rf /")

    def test_temperature_uses_the_mode_target_and_clamps(self):
        self.assertEqual(self.payload("temp", "23"),
                         {"temperatureInUnits": {"coolTargetTemperature": 23, "unit": "C"}})
        self.assertEqual(self.payload("temp", "40"),
                         {"temperatureInUnits": {"coolTargetTemperature": 30, "unit": "C"}})
        heat = dict(STATE, airConJobMode={"currentJobMode": "HEAT"})
        self.assertEqual(self.payload("temp", "10", heat),
                         {"temperatureInUnits": {"heatTargetTemperature": 16, "unit": "C"}})
        auto = dict(STATE, airConJobMode={"currentJobMode": "AUTO"})
        self.assertEqual(self.payload("temp", "22.3", auto),
                         {"temperatureInUnits": {"autoTargetTemperature": 22.5, "unit": "C"}})
        with self.assertRaises(thinq.ThinQError):
            self.payload("temp", "warm")


class CommandTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        env = {"XDG_CONFIG_HOME": self.tmp.name + "/config", "XDG_CACHE_HOME": self.tmp.name + "/cache"}
        patcher = mock.patch.dict(os.environ, env)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.tmp.cleanup)

    def run_main(self, *args):
        out = io.StringIO()
        with redirect_stdout(out):
            code = thinq.main(["omarchy-thinq", *args])
        return code, json.loads(out.getvalue())

    def test_not_configured(self):
        code, data = self.run_main("status")
        self.assertEqual(code, 2)
        self.assertEqual(data, {"ok": False, "configured": False, "error": "not-configured",
                                "message": "run omarchy-thinq setup"})

    def test_status_caches_the_profile_and_control_posts(self):
        thinq.write_private(thinq.config_path(), CFG)
        self.assertEqual(oct(thinq.config_path().stat().st_mode & 0o777), "0o600")
        calls = []

        def fake(cfg, method, endpoint, body=None):
            calls.append((method, endpoint, body))
            return {"devices/dev-1/profile": PROFILE, "devices/dev-1/state": STATE}.get(endpoint, {})

        with mock.patch.object(thinq, "request", fake):
            self.assertEqual(self.run_main("status")[1]["target"], 22)
            self.assertEqual(self.run_main("status")[1]["target"], 22)
            code, data = self.run_main("temp", "21")
        self.assertEqual(code, 0)
        self.assertEqual([c[1] for c in calls].count("devices/dev-1/profile"), 1)
        self.assertEqual(calls[-1], ("POST", "devices/dev-1/control",
                                     {"temperatureInUnits": {"coolTargetTemperature": 21, "unit": "C"}}))

    def test_api_error_is_reported_as_json(self):
        thinq.write_private(thinq.config_path(), CFG)

        def fail(*a, **k):
            raise thinq.ThinQError("1103", "INVALID_TOKEN")

        with mock.patch.object(thinq, "request", fail):
            code, data = self.run_main("status")
        self.assertEqual(code, 1)
        self.assertEqual((data["ok"], data["configured"], data["error"]), (False, True, "1103"))

    def test_request_headers_and_region(self):
        seen = {}

        class Resp(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, *a):
                return False

        def urlopen(req, timeout):
            seen["url"], seen["headers"], seen["timeout"] = req.full_url, dict(req.header_items()), timeout
            return Resp(b'{"response": [1]}')

        with mock.patch.object(thinq.urllib.request, "urlopen", urlopen):
            self.assertEqual(thinq.request(CFG, "GET", "devices"), [1])
        self.assertEqual(seen["url"], "https://api-aic.lgthinq.com/devices")
        self.assertEqual(seen["headers"]["X-country"], "BR")
        self.assertEqual(seen["headers"]["Authorization"], "Bearer thinqpat_abcdefghij123")
        self.assertEqual(seen["timeout"], thinq.TIMEOUT)


class JetTest(unittest.TestCase):
    STORE = {"refresh_token": "r", "thinq2": "https://aic-service.lgthinq.com:46030/v1/",
             "oauth_base": "https://us.lgeapi.com/", "access_token": "a", "expires_at": 4102444800,
             "deviceId": "2ff02295-b7ec-16df-b490-1c392918ce6f"}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        patcher = mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": self.tmp.name, "XDG_CACHE_HOME": self.tmp.name})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.tmp.cleanup)

    def test_without_private_login_jet_is_null_and_refused(self):
        self.assertIsNone(thinq.jet_state(CFG))
        with self.assertRaises(thinq.ThinQError) as err:
            thinq.jet_control(CFG, STATE, "on")
        self.assertEqual(err.exception.code, "private-not-configured")

    def test_jet_reads_the_snapshot_and_sends_control_sync(self):
        thinq.write_private(thinq.private_path(), dict(self.STORE))
        calls = []

        def fake(method, url, headers, data=None):
            calls.append((method, url, json.loads(data) if data else None, headers.get("x-emp-token")))
            return {"resultCode": "0000", "result": {"snapshot": {"airState.wMode.jet": 1.0}}}

        with mock.patch.object(thinq, "v2_http", fake):
            self.assertTrue(thinq.jet_state(CFG))
            sent = thinq.jet_control(CFG, STATE, "off")
        self.assertEqual(sent["sent"]["dataValue"], 0)
        self.assertEqual(calls[-1][:3], ("POST", self.STORE["thinq2"] + f"service/devices/{self.STORE['deviceId']}/control-sync",
                                         {"ctrlKey": "basicCtrl", "command": "Set", "dataKey": "airState.wMode.jet", "dataValue": 0}))
        self.assertEqual(calls[-1][3], "a")

    def test_jet_on_needs_cool_and_power(self):
        thinq.write_private(thinq.private_path(), dict(self.STORE))
        auto = dict(STATE, airConJobMode={"currentJobMode": "AUTO"})
        off = dict(STATE, operation={"airConOperationMode": "POWER_OFF"})
        with mock.patch.object(thinq, "v2_http", side_effect=AssertionError("no request expected")):
            for state in (auto, off):
                with self.assertRaises(thinq.ThinQError):
                    thinq.jet_control(CFG, state, "on")

    def test_expired_token_is_refreshed_once(self):
        thinq.write_private(thinq.private_path(), dict(self.STORE))
        answers = [thinq.ThinQError("0102", "expired"),
                   {"access_token": "b", "expires_in": "3600"},
                   {"account": {"userNo": "u1"}},
                   {"resultCode": "0000", "result": {"snapshot": {"airState.wMode.jet": 0}}}]
        seen = []

        def fake(method, url, headers, data=None):
            seen.append(url)
            answer = answers.pop(0)
            if isinstance(answer, Exception):
                raise answer
            return answer

        with mock.patch.object(thinq, "v2_http", fake):
            self.assertFalse(thinq.jet_state(CFG))
        self.assertIn("oauth/1.0/oauth2/token", seen[1])
        self.assertEqual(thinq.load_private()["access_token"], "b")

    def test_unreachable_private_api_does_not_break_status(self):
        thinq.write_private(thinq.private_path(), dict(self.STORE))
        with mock.patch.object(thinq, "v2_http", side_effect=thinq.ThinQError("network", "down")):
            self.assertIsNone(thinq.jet_state(CFG))

    def test_store_with_foreign_hosts_is_ignored(self):
        thinq.write_private(thinq.private_path(), dict(self.STORE, thinq2="https://example.invalid/"))
        self.assertIsNone(thinq.load_private())

    def test_pick_device(self):
        acs = [{"deviceId": "a1", "alias": "Sala"}, {"deviceId": "b2", "alias": "Quarto"}]
        self.assertEqual(thinq.v2_pick_device(CFG, acs), "b2")
        self.assertEqual(thinq.v2_pick_device(CFG, acs[:1]), "a1")
        self.assertIsNone(thinq.v2_pick_device(dict(CFG, name="Cozinha"), acs))


if __name__ == "__main__":
    unittest.main()
