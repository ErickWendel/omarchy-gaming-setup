import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).parents[1] / "components/quest-vr/bind_reset_view.py"


def button(index, instant, extended="None"):
    return {"buttonIndex": index, "instantActionCode": instant, "extendedActionCode": extended}


def acc_file(buttons, product="G923 Racing Wheel for Xbox One and PC"):
    data = {"commandDevices": [
        {"productName": "Other pad", "raceCommandButtonList": [button(9, "Horn")]},
        {"productName": product, "uICommandButtonList": [button(9, "Back")],
         "raceCommandButtonList": buttons}]}
    return json.dumps(data, indent="\t").replace("\n", "\r\n")


AC_FILE = ("[CONTROLLERS]\r\nCON0=Wireless Controller\r\nCON1=Logitech G923 for Xbox One and PC\r\n\r\n"
           "[GEARUP]\r\nJOY=1\r\nBUTTON=4\r\n\r\n"
           "[__CM_RESET_CAMERA_VR]\r\nJOY=-1\r\nBUTTON=-1\r\nBUTTON_MODIFICATOR=-1\r\n\r\n"
           "[NAME]\r\nTEXT=caf\xe9\r\n")


class BindResetView(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.file = self.root / "controls"
        self.backups = self.root / "backups"

    def run_script(self, game, content, *args):
        self.file.write_bytes(content.encode("latin-1"))
        return self.rerun(game, *args)

    def rerun(self, game, *args):
        return subprocess.run([sys.executable, "-I", SCRIPT, game, self.file, *args],
                              capture_output=True, text=True).returncode

    def write(self, game, content):
        return self.run_script(game, content, "--write", "--backup-dir", self.backups)

    def text(self):
        return self.file.read_bytes().decode("latin-1")

    def test_acc_changes_only_the_wheels_race_button(self):
        before = acc_file([button(4, "GearUp"), button(9, "CycleWiper")])
        self.assertEqual(self.run_script("acc", before), 1)
        self.assertEqual(self.text(), before)
        self.assertEqual(self.write("acc", before), 0)
        self.assertEqual(self.text(), acc_file([button(4, "GearUp"), button(9, "CycleWiper", "ResetVRPosition")]))
        self.assertEqual((self.backups / "acc-controls").read_bytes().decode(), before)
        self.assertEqual(self.rerun("acc"), 0)

    def test_acc_keeps_a_reset_on_another_button(self):
        before = acc_file([button(3, "ResetVRPosition"), button(9, "CycleWiper")])
        self.assertEqual(self.write("acc", before), 0)
        self.assertEqual(self.text(), before)

    def test_acc_never_replaces_another_action_or_wheel(self):
        for before in (acc_file([button(9, "CycleWiper", "Pause")]), acc_file([button(4, "GearUp")]),
                       acc_file([button(9, "CycleWiper")], product="G29"), "not json"):
            self.assertEqual(self.write("acc", before), 2)
            self.assertEqual(self.text(), before)

    def test_ac_uses_the_wheels_own_number_and_keeps_other_bytes(self):
        self.assertEqual(self.run_script("ac", AC_FILE), 1)
        self.assertEqual(self.write("ac", AC_FILE), 0)
        self.assertEqual(self.text(), AC_FILE.replace("JOY=-1\r\nBUTTON=-1", "JOY=1\r\nBUTTON=9"))
        self.assertEqual(self.rerun("ac"), 0)

    def test_ac_keeps_an_existing_reset(self):
        before = AC_FILE.replace("JOY=-1\r\nBUTTON=-1", "JOY=1\r\nBUTTON=6")
        self.assertEqual(self.write("ac", before), 0)
        self.assertEqual(self.text(), before)

    def test_ac_refuses_a_used_button_or_missing_section(self):
        for before in (AC_FILE.replace("BUTTON=4", "BUTTON=9"), AC_FILE.replace("__CM_RESET", "__CM_OTHER"),
                       AC_FILE.replace("G923", "G29"), AC_FILE.replace("JOY=-1\r\nBUTTON=-1", "JOY=0\r\nBUTTON=2")):
            self.assertEqual(self.write("ac", before), 2)
            self.assertEqual(self.text(), before)


if __name__ == "__main__":
    unittest.main()
