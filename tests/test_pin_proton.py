import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).parents[1] / "components"
SPEC = importlib.util.spec_from_file_location(
    "configure_steam", ROOT / "assetto-corsa/configure_steam.py"
)
EDITOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EDITOR)

# A fresh Steam install: no game has a Proton override yet.
FRESH_CONFIG = (
    '"InstallConfigStore"\n{\n'
    '\t"Software"\n\t{\n'
    '\t\t"Valve"\n\t\t{\n'
    '\t\t\t"Steam"\n\t\t\t{\n'
    '\t\t\t\t"AutoUpdateWindowEnabled"\t\t"0"\n'
    '\t\t\t}\n\t\t}\n\t}\n}\n'
)
BLOCK = ["InstallConfigStore", *EDITOR.STEAM, "CompatToolMapping", "1091500"]
VALUES = {"name": "proton_11", "config": "", "priority": "250"}


class PinProtonTests(unittest.TestCase):
    def test_creates_compat_tool_mapping_on_a_fresh_install(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root, "config.vdf")
            path.write_text(FRESH_CONFIG)
            self.assertTrue(EDITOR.configure(path, BLOCK, VALUES))
            text = path.read_text()
            self.assertFalse(EDITOR.configure(path, BLOCK, VALUES))
        self.assertIn('\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n\t\t\t\t\t"1091500"\n', text)
        self.assertIn('"name"\t\t"proton_11"', text)
        self.assertIn('"AutoUpdateWindowEnabled"', text)


if __name__ == "__main__":
    unittest.main()
