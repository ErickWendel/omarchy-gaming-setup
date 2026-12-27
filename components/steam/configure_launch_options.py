#!/usr/bin/env python3
"""Prefix managed Steam games' launch options with omarchy-match-resolution."""

from __future__ import annotations

import argparse
import datetime as dt
import importlib.machinery
import importlib.util
import os
from pathlib import Path
import shutil
import sys
import tempfile

import vdf

COMPONENT_DIR = Path(__file__).resolve().parent
LOADER = importlib.machinery.SourceFileLoader(
    "match_resolution", str(COMPONENT_DIR / "match-resolution")
)
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
MATCH_RESOLUTION = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = MATCH_RESOLUTION
LOADER.exec_module(MATCH_RESOLUTION)


def with_wrapper(options: str, wrapper: str) -> str:
    """Return launch options that run ``wrapper`` before the game command."""
    if wrapper in options:
        return options
    options = options.strip()
    if "%command%" in options:
        return options.replace("%command%", f"{wrapper} %command%", 1)
    # Options without %command% are arguments for the game itself.
    return f"{wrapper} %command% {options}".rstrip()


# Game arguments some managed games also need after %command%.
# Cyberpunk 2077: go straight to the game instead of CD Projekt's REDlauncher,
# a Qt window that runs badly under Proton and needs a click every launch.
GAME_ARGUMENTS = {"1091500": "--launcher-skip"}


def with_arguments(options: str, arguments: str) -> str:
    """Return launch options that pass ``arguments`` to the game once."""
    if not arguments or arguments in options.split():
        return options
    return f"{options} {arguments}"


def configure(localconfig: dict, wrapper: str, appids) -> list[str]:
    apps = (
        localconfig.setdefault("UserLocalConfigStore", {})
        .setdefault("Software", {})
        .setdefault("Valve", {})
        .setdefault("Steam", {})
        .setdefault("apps", {})
    )
    changed = []
    for appid in appids:
        app = apps.setdefault(appid, {})
        current = app.get("LaunchOptions", "")
        updated = with_arguments(with_wrapper(current, wrapper), GAME_ARGUMENTS.get(appid, ""))
        if updated != current:
            app["LaunchOptions"] = updated
            changed.append(appid)
    return changed


def configure_shortcuts(shortcuts: dict, wrapper: str, appids) -> list[str]:
    """The same for non-Steam shortcuts; one that does not exist is skipped."""
    changed = []
    for item in shortcuts.get("shortcuts", {}).values():
        appid = str(int(item.get("appid", 0)) & 0xFFFFFFFF)  # stored signed
        if appid not in appids:
            continue
        key = "LaunchOptions" if "LaunchOptions" in item else "launchoptions"
        updated = with_wrapper(item.get(key, ""), wrapper)
        if updated != item.get(key, ""):
            item[key] = updated
            changed.append(appid)
    return changed


def replace_file(path: Path, write) -> None:
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    with os.fdopen(fd, "wb") as stream:
        write(stream)
    os.chmod(temporary, path.stat().st_mode & 0o777)
    os.replace(temporary, path)


def steam_is_running() -> bool:
    for comm in Path("/proc").glob("[0-9]*/comm"):
        try:
            if comm.read_text(encoding="utf-8").strip() == "steam":
                return True
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    return False


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--localconfig", type=Path, required=True)
    parser.add_argument("--wrapper", type=Path, required=True)
    parser.add_argument("--backup-dir", type=Path)
    args = parser.parse_args()

    if steam_is_running():
        print("Steam is running; exit Steam before changing launch options.", file=sys.stderr)
        return 2
    if not args.localconfig.is_file():
        print(f"Missing Steam configuration: {args.localconfig}", file=sys.stderr)
        return 2

    games = MATCH_RESOLUTION.GAMES
    with args.localconfig.open(encoding="utf-8") as stream:
        localconfig = vdf.load(stream)
    steam_changed = configure(
        localconfig, str(args.wrapper), [a for a, g in games.items() if not (g.shortcut or g.has_wrapper)]
    )
    shortcuts_path = args.localconfig.with_name("shortcuts.vdf")
    shortcuts, shortcuts_changed = {}, []
    if shortcuts_path.is_file():
        shortcuts = vdf.binary_loads(shortcuts_path.read_bytes())
        shortcuts_changed = configure_shortcuts(
            shortcuts, str(args.wrapper), {a for a, g in games.items() if g.shortcut}
        )
    changed = steam_changed + shortcuts_changed
    if not changed:
        print("Steam launch options are already current.")
        return 0

    backup_dir = args.backup_dir or (
        Path.home()
        / ".local/state/omarchy-gaming-setup/backups"
        / dt.datetime.now().strftime("%Y%m%d-%H%M%S-launch-options")
    )
    backup_dir.mkdir(parents=True, exist_ok=False)
    if steam_changed:
        shutil.copy2(args.localconfig, backup_dir / args.localconfig.name)
        text = vdf.dumps(localconfig, pretty=True)
        replace_file(args.localconfig, lambda stream: stream.write(text.encode("utf-8")))
    if shortcuts_changed:
        shutil.copy2(shortcuts_path, backup_dir / shortcuts_path.name)
        replace_file(shortcuts_path, lambda stream: stream.write(vdf.binary_dumps(shortcuts)))
    for appid in changed:
        name = MATCH_RESOLUTION.GAMES[appid].name
        print(f"{appid}: {name}: launch options run {args.wrapper.name}")
    print(f"Backup: {backup_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
