#!/usr/bin/env python3
"""Bind "reset VR view" to a G923 button in Assetto Corsa and Competizione.

usage: bind_reset_view.py {acc|ac} FILE [--write --backup-dir DIR]

Without --write it only reports. Exit codes: 0 bound, 1 not bound,
2 cannot be bound automatically (the reason is on stderr).
A reset binding the user already has on the wheel is kept, and a button that
does something else is never overwritten. Only the binding's own values
change; the rest of the file stays byte for byte.
"""
import argparse
import copy
import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

BUTTON = 9  # G923 LSB
WHEEL = "G923"
ACC_ACTION = "ResetVRPosition"
AC_SECTION = "__CM_RESET_CAMERA_VR"


class CannotBind(Exception):
    pass


def bind_acc(text):
    """Return text with the reset on the held press of BUTTON (tap keeps its action)."""
    data = json.loads(text)
    wheel = next((d for d in data.get("commandDevices", []) if WHEEL in d.get("productName", "")), None)
    if wheel is None:
        raise CannotBind("no G923 in this file; open the game's controls once with the wheel on")
    buttons = wheel.get("raceCommandButtonList", [])
    if any(ACC_ACTION in (b.get("instantActionCode"), b.get("extendedActionCode")) for b in buttons):
        return text
    index = next((i for i, b in enumerate(buttons) if b.get("buttonIndex") == BUTTON), None)
    if index is None:
        raise CannotBind(f"button {BUTTON} has no entry; bind any action to it in the game first")
    if buttons[index].get("extendedActionCode") != "None":
        raise CannotBind(f"holding button {BUTTON} already does {buttons[index].get('extendedActionCode')}")
    buttons[index]["extendedActionCode"] = ACC_ACTION
    # Edit the text, not the parsed data, so the game's own formatting stays.
    # The right spot is the one that gives exactly the data wanted above.
    for match in re.finditer(r'("extendedActionCode"\s*:\s*)"None"', text):
        edited = text[:match.start()] + match[1] + f'"{ACC_ACTION}"' + text[match.end():]
        if json.loads(edited) == data:
            return edited
    raise CannotBind("unexpected file layout")


def ini_sections(text):
    """Map section name to (start, end) of its body."""
    heads = list(re.finditer(r"^\[([^\]\r\n]+)\][^\n]*\n?", text, re.M))
    ends = [h.start() for h in heads[1:]] + [len(text)]
    return {h[1]: (h.end(), end) for h, end in zip(heads, ends)}


def ini_value(body, key):
    match = re.search(rf"^{re.escape(key)}=([^\r\n]*)", body, re.M)
    return match[1].strip() if match else None


def bind_ac(text):
    sections = {name: text[a:b] for name, (a, b) in ini_sections(text).items()}
    wheel = next((m[1] for m in re.finditer(r"^CON(\d+)=([^\r\n]*)", sections.get("CONTROLLERS", ""), re.M)
                  if WHEEL in m[2]), None)
    if wheel is None:
        raise CannotBind("no G923 in this file; open Content Manager's controls once with the wheel on")
    body = sections.get(AC_SECTION)
    if body is None or ini_value(body, "JOY") is None or ini_value(body, "BUTTON") is None:
        raise CannotBind(f"no [{AC_SECTION}] section; save the controls once in Content Manager")
    if ini_value(body, "JOY") == wheel and ini_value(body, "BUTTON") != "-1":
        return text
    if ini_value(body, "BUTTON") != "-1":
        raise CannotBind("reset view is already bound on another controller")
    for name, other in sections.items():
        if ini_value(other, "JOY") == wheel and ini_value(other, "BUTTON") == str(BUTTON):
            raise CannotBind(f"button {BUTTON} is already used by [{name}]")
    start, end = ini_sections(text)[AC_SECTION]
    new = re.sub(r"^JOY=[^\r\n]*", f"JOY={wheel}", body, count=1, flags=re.M)
    new = re.sub(r"^BUTTON=[^\r\n]*", f"BUTTON={BUTTON}", new, count=1, flags=re.M)
    return text[:start] + new + text[end:]


def replace_file(path, data):
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
        shutil.copystat(path, temporary)
        os.replace(temporary, path)
    except BaseException:
        os.unlink(temporary)
        raise


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("game", choices=("acc", "ac"))
    parser.add_argument("file", type=Path)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--backup-dir", type=Path)
    args = parser.parse_args(argv)
    if args.write and not args.backup_dir:
        parser.error("--write needs --backup-dir")
    raw = args.file.read_bytes()
    # latin-1 maps every byte to one character and back, so nothing is lost.
    encoding = "utf-8" if args.game == "acc" else "latin-1"
    try:
        text = raw.decode(encoding)
        edited = (bind_acc if args.game == "acc" else bind_ac)(text)
    except (CannotBind, ValueError) as error:
        print(error, file=sys.stderr)
        return 2
    if edited == text:
        return 0
    if not args.write:
        return 1
    args.backup_dir.mkdir(parents=True, exist_ok=True)
    backup = args.backup_dir / f"{args.game}-{args.file.name}"
    if not backup.exists():  # keep the oldest: the file before this module
        shutil.copy2(args.file, backup)
    replace_file(args.file, edited.encode(encoding))
    return 0


if __name__ == "__main__":
    sys.exit(main())
