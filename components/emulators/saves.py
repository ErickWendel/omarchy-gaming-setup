#!/usr/bin/env python3
"""Keep emulator saves on the games disk, so every PC plays the same ones.

EmuDeck does the opposite of what two PCs need: the saves stay in each home
folder and <Emulation>/saves/<emulator>/<name> is a link back to them. After
the move from the Steam Deck those links named /home/deck and an old mount.
Here the games disk holds the real folders and each home links to them.
EmuDeck leaves a real folder in <Emulation>/saves alone.

install|check|dry-run. install refuses while an emulator runs. Files it
replaces are first copied below the state folder's backups.
"""
import argparse
import filecmp
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

# Folder groups: (name, whole, [(folder in home, folder in Emulation/saves)]).
# whole: the folders only make sense together (Ryujinx numbers its saves and
# keeps the index in system/save), so one side is taken complete, never a mix.
RETROARCH = ".var/app/org.libretro.RetroArch/config/retroarch"
GROUPS = [
    ("retroarch", False, [(f"{RETROARCH}/saves", "retroarch/saves"),
                          (f"{RETROARCH}/states", "retroarch/states")]),
    ("ryujinx", True, [(".config/Ryujinx/bis/user/save", "ryujinx/saves"),
                       (".config/Ryujinx/bis/user/saveMeta", "ryujinx/saveMeta"),
                       (".config/Ryujinx/bis/system/save", "ryujinx/system_saves")]),
    ("duckstation", False, [(".local/share/duckstation/memcards", "duckstation/saves"),
                            (".local/share/duckstation/savestates", "duckstation/states")]),
    ("shadps4", False, [(".local/share/shadPS4/savedata", "shadps4/saves"),
                        (".local/share/shadPS4/home", "shadps4/home")]),
    ("azahar", False, [(".local/share/azahar-emu/states", "azahar/states")]),
]
# Emulators that already write to the games disk: only EmuDeck's link is stale.
RELINK = {
    "azahar/saves": "storage/azahar/sdmc",
    "rpcs3/saves": "storage/rpcs3/dev_hdd0/home/00000001/savedata",
    "rpcs3/trophy": "storage/rpcs3/dev_hdd0/home/00000001/trophy",
    "Vita3K/saves": "storage/Vita3K/ux0/user/00/savedata",
    "xenia/saves": "roms/xbox360/content",
}
EMULATORS = ["retroarch", "Ryujinx", "duckstation-qt", "shadps4", "azahar", "rpcs3",
             "Vita3K", "pcsx2-qt"]


def files(folder):
    return [p for p in sorted(folder.rglob("*")) if p.is_file()] if folder.is_dir() else []


class Saves:
    def __init__(self, home, emulation, backups, dry=False):
        self.home, self.emulation, self.backups, self.dry = home, emulation, backups, dry
        self.shared = emulation / "saves"
        self.changes = 0

    def say(self, text):
        self.changes += 1
        print(("would " if self.dry else "") + text)

    def backup(self, path, label):
        target = self.backups / label
        target.parent.mkdir(parents=True, exist_ok=True)
        if path.is_dir():
            shutil.copytree(path, target, symlinks=True, dirs_exist_ok=True)
        else:
            shutil.copy2(path, target)

    def merge(self, src, dst, label):
        """Copy src into dst; the newest file wins and the other is backed up."""
        for f in files(src):
            rel = f.relative_to(src)
            to = dst / rel
            if to.exists():
                if filecmp.cmp(f, to, shallow=False):
                    continue
                if f.stat().st_mtime <= to.stat().st_mtime:
                    self.backup(f, f"{label}/this-pc/{rel}")
                    continue
                self.backup(to, f"{label}/games-disk/{rel}")
            to.parent.mkdir(parents=True, exist_ok=True)
            tmp = to.with_name(to.name + ".omarchy-tmp")
            shutil.copy2(f, tmp)
            os.replace(tmp, to)

    def group(self, name, whole, pairs):
        pairs = [(self.home / h, self.shared / s, s) for h, s in pairs]
        todo = [p for p in pairs if not linked(p[0], p[1])]
        if not todo and all(d.is_dir() and not d.is_symlink() for _, d, _ in pairs):
            return
        have_shared = any(files(d) for _, d, _ in pairs if not d.is_symlink())
        have_local = any(files(h) for h, _, _ in todo if not h.is_symlink())
        self.say(f"keep {name} saves on the games disk"
                 + (" (this PC's saves are merged in)" if have_local and not (whole and have_shared) else ""))
        if self.dry:
            return
        for local, shared, label in pairs:
            if shared.is_symlink():
                shared.unlink()
            shared.mkdir(parents=True, exist_ok=True)
        for local, shared, label in todo:
            if local.is_symlink():
                local.unlink()
            elif local.is_dir():
                if files(local):
                    self.backup(local, f"{label}/before")
                    if not (whole and have_shared):
                        self.merge(local, shared, label)
                shutil.rmtree(local)
            local.parent.mkdir(parents=True, exist_ok=True)
            local.symlink_to(shared)

    def relink(self):
        for link, target in RELINK.items():
            link, target = self.shared / link, self.emulation / target
            if not link.is_symlink() or link.exists():
                continue
            self.say(f"point {link.relative_to(self.shared)} at {target.relative_to(self.emulation)}")
            if not self.dry:
                target.mkdir(parents=True, exist_ok=True)
                link.unlink()
                link.symlink_to(os.path.relpath(target, link.parent))

    def edit(self, path, rules):
        """Rewrite settings lines, keeping a backup. Missing files are left alone."""
        if not path.is_file():
            return
        old = path.read_text()
        new = old
        for pattern, value in rules:
            new = re.sub(pattern, lambda _m, v=value: v, new, flags=re.M)
        if new == old:
            return
        self.say(f"use the games disk in {path.relative_to(self.home)}")
        if not self.dry:
            self.backup(path, f"config/{path.relative_to(self.home)}")
            path.write_text(new)

    def configs(self):
        storage = self.emulation / "storage"
        azahar = [(rf"^{k}=.*$", f"{k}={v}") for k, v in (
            ("nand_directory", f"{storage}/azahar/nand/"), ("sdmc_directory", f"{storage}/azahar/sdmc/"),
            ("use_custom_storage", "true"))]
        azahar += [(rf"^{k}\\default=.*$", rf"{k}\default=false")
                   for k in ("nand_directory", "sdmc_directory", "use_custom_storage")]
        # Never move an emulator off a folder that holds something.
        if not files(self.home / ".local/share/azahar-emu/sdmc"):
            self.edit(self.home / ".config/azahar-emu/qt-config.ini", azahar)
        # (Vita3K creates ux0/user/00/user.xml by itself; that is not data.)
        vita = self.home / ".local/share/Vita3K/Vita3K/ux0"
        if not files(vita / "app") and not files(vita / "user/00/savedata"):
            self.edit(self.home / ".config/Vita3K/config.yml",
                      [(r"^pref-path: .*$", f"pref-path: {storage}/Vita3K/")])
        self.edit(self.home / ".local/share/duckstation/settings.ini",
                  [(r"/run/media/[^/\n]+/GExtended/Emulation", str(self.emulation))])

    def run(self):
        for group in GROUPS:
            self.group(*group)
        self.relink()
        self.configs()
        return self.changes


def linked(local, shared):
    return local.is_symlink() and os.readlink(local) == str(shared)


def running():
    return [e for e in EMULATORS
            if subprocess.run(["pgrep", "-x", e[:15]], stdout=subprocess.DEVNULL).returncode == 0]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("action", choices=["install", "check", "dry-run"])
    ap.add_argument("--emulation", type=Path, required=True)
    ap.add_argument("--home", type=Path, default=Path.home())
    ap.add_argument("--state", type=Path)
    args = ap.parse_args()
    if not (args.emulation / "saves").is_dir():
        print(f"FAIL emulator saves: {args.emulation}/saves is not reachable")
        return 1
    state = args.state or args.home / ".local/state/omarchy-gaming-setup"
    backups = state / "backups/emulator-saves" / time.strftime("%Y%m%d-%H%M%S")
    if args.action == "install" and (busy := running()):
        print(f"FAIL emulator saves: close {', '.join(busy)} first")
        return 1
    saves = Saves(args.home, args.emulation, backups, dry=args.action != "install")
    changes = saves.run()
    if args.action == "check":
        print("FAIL emulator saves: run emulators.sh install" if changes
              else "OK   emulator saves live on the games disk")
        return 1 if changes else 0
    if not changes:
        print("OK   emulator saves live on the games disk")
    elif args.action == "install" and backups.exists():
        print(f"Backups: {backups}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
