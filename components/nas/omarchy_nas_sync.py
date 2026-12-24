"""Three-way folder sync between the laptop's copy of a game and the desktop's.

Used by omarchy-nas-offline. The base remembers, per file, what each side
looked like after the last sync: {path: [local [size, mtime_ns], remote [...]]}.
Comparing both sides with it tells who changed a file, so:

  changed or added on one side   copied to the other
  changed on both                same bytes: nothing; otherwise a conflict,
                                 settled by `winner` or left for the user
  deleted on one side            reported, never repeated on the other side

A first download is the same sync with an empty base and an empty local side.

Nothing is overwritten halfway: files are copied beside their target and
renamed over it, and a target that changed after it was scanned is left for the
next pass. A folder that cannot be read raises; it never counts as empty.
"""
import fnmatch
import hashlib
import json
import os
import stat

PART = ".omarchy-nas-part-"
CHUNK = 4 * 1024 * 1024
# Written by the games on every run and useless on the other machine.
IGNORE = ("*.log", "*.dxvk-cache", "*.tmp", "*.dmp", "crash_logs/*", "*/crash_logs/*", PART + "*", "*/" + PART + "*")


class Unavailable(Exception):
    """A side cannot be read completely; syncing would guess."""


class Cancelled(Exception):
    pass


def ignored(rel, patterns):
    low = rel.lower()
    return any(fnmatch.fnmatchcase(low, p.lower()) for p in patterns)


def scan(top, patterns=IGNORE):
    """{relative path: [size, mtime_ns]} of the regular files under top."""
    out = {}

    def walk(path, prefix):
        try:
            with os.scandir(path) as it:
                entries = list(it)
            for e in entries:
                rel = prefix + e.name
                if e.is_symlink():
                    continue
                if e.is_dir(follow_symlinks=False):
                    if not ignored(rel + "/", patterns):
                        walk(e.path, rel + "/")
                elif e.is_file(follow_symlinks=False) and not ignored(rel, patterns):
                    st = e.stat(follow_symlinks=False)
                    out[rel] = [st.st_size, st.st_mtime_ns]
        except OSError as err:
            raise Unavailable(f"cannot read {path}: {err.strerror}") from err

    walk(top, "")
    return out


def file_stat(path):
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    except OSError as err:
        raise Unavailable(f"cannot read {path}: {err.strerror}") from err
    return [st.st_size, st.st_mtime_ns] if stat.S_ISREG(st.st_mode) else ["not a file", 0]


def same_content(a, b, stop=lambda: False):
    try:
        with open(a, "rb") as fa, open(b, "rb") as fb:
            while True:
                if stop():
                    raise Cancelled()
                x, y = fa.read(CHUNK), fb.read(CHUNK)
                if x != y:
                    return False
                if not x:
                    return True
    except OSError as err:
        raise Unavailable(f"cannot compare {a}: {err.strerror}") from err


class Plan:
    def __init__(self):
        self.pull, self.push, self.check = [], [], []
        self.deleted_local, self.deleted_remote = [], []
        self.conflicts, self.adopt, self.drop = [], [], []
        self.local, self.remote = {}, {}

    def bytes(self, side):
        rels, src = (self.pull, self.remote) if side == "pull" else (self.push, self.local)
        return sum(src[r][0] for r in rels)

    @property
    def settled(self):
        return not (self.pull or self.push or self.check or self.conflicts)


def make_plan(base, local, remote):
    if base and not remote:
        raise Unavailable("the desktop's folder is empty; refusing to treat that as deleted")
    p = Plan()
    p.local, p.remote = local, remote
    for rel in sorted(base.keys() | local.keys() | remote.keys()):
        l, r, b = local.get(rel), remote.get(rel), base.get(rel)
        if l is None and r is None:
            p.drop.append(rel)
        elif b is None:
            if l is None:
                p.pull.append(rel)
            elif r is None:
                p.push.append(rel)
            elif l == r:
                p.adopt.append(rel)
            else:
                p.check.append(rel)
        else:
            lc, rc = l != b[0], r != b[1]
            if l is None:
                (p.pull if rc else p.deleted_local).append(rel)
            elif r is None:
                (p.push if lc else p.deleted_remote).append(rel)
            elif lc and rc:
                p.check.append(rel)
            elif lc:
                p.push.append(rel)
            elif rc:
                p.pull.append(rel)
    return p


def settle(plan, local_dir, remote_dir, winner=None, stop=lambda: False):
    """Turn each file both sides changed into adopt, pull, push or conflict.

    winner: "local" or "remote" decides differing files. "remote-only" is for a
    local copy that is broken (an unfinished update): nothing of it is pushed.
    """
    if winner == "remote-only":
        for rel in plan.push:
            if rel in plan.remote:
                plan.pull.append(rel)
        plan.push = []
        plan.pull += plan.deleted_local
        plan.deleted_local = []
    for rel in plan.check:
        l, r = plan.local[rel], plan.remote[rel]
        if l[0] == r[0] and same_content(os.path.join(local_dir, rel), os.path.join(remote_dir, rel), stop):
            plan.adopt.append(rel)
        elif winner in ("remote", "remote-only"):
            plan.pull.append(rel)
        elif winner == "local":
            plan.push.append(rel)
        else:
            plan.conflicts.append(rel)
    plan.check = []
    return plan


def safe_join(top, rel):
    path = os.path.join(top, rel)
    if os.path.isabs(rel) or ".." in rel.split("/"):
        raise ValueError(f"path leaves the folder: {rel}")
    parent = os.path.dirname(path)
    if os.path.exists(parent) and os.path.commonpath([os.path.realpath(parent), os.path.realpath(top)]) != os.path.realpath(top):
        raise ValueError(f"a link leads out of the folder: {rel}")
    return path


def copy_file(src, dst, want_src, want_dst, backup=None, progress=lambda n: None, stop=lambda: False):
    """Copy src over dst and return dst's new [size, mtime], or None when
    either side is no longer what the plan saw. An interrupted copy resumes."""
    tag = hashlib.sha1(f"{os.path.basename(dst)}|{want_src}".encode()).hexdigest()[:20]
    part = os.path.join(os.path.dirname(dst), PART + tag)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if file_stat(src) != want_src:
        return None
    done = 0
    try:
        done = os.lstat(part).st_size
    except FileNotFoundError:
        pass
    if done > want_src[0]:
        os.unlink(part)
        done = 0
    progress(done)
    with open(src, "rb") as fs, open(part, "ab") as fd:
        fs.seek(done)
        while True:
            if stop():
                raise Cancelled()
            block = fs.read(CHUNK)
            if not block:
                break
            fd.write(block)
            progress(len(block))
        fd.flush()
        os.fsync(fd.fileno())
    if file_stat(src) != want_src or os.path.getsize(part) != want_src[0]:
        os.unlink(part)
        return None
    os.chmod(part, stat.S_IMODE(os.stat(src).st_mode) | 0o600)
    os.utime(part, ns=(want_src[1], want_src[1]))
    if file_stat(dst) != want_dst:
        os.unlink(part)
        return None
    if backup and want_dst is not None:
        os.makedirs(os.path.dirname(backup), exist_ok=True)
        os.link(dst, backup) if not os.path.exists(backup) else None
    os.replace(part, dst)
    return file_stat(dst)


def load_base(path):
    """An unreadable base must not look like a first sync: let it raise."""
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def save_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.new"
    with open(tmp, "w") as f:
        json.dump(data, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


def apply(plan, local_dir, remote_dir, base, save=lambda: None, backup_local=None, backup_remote=None,
          progress=lambda n: None, stop=lambda: False, may_push=lambda: True):
    """Run a settled plan, updating base file by file. Returns the files left
    for the next pass (they changed meanwhile, or the desktop was busy)."""
    left = []
    for rel in plan.drop:
        base.pop(rel, None)
    for rel in plan.adopt:
        base[rel] = [plan.local[rel], plan.remote[rel]]
    try:
        for n, (rel, pull) in enumerate([(r, True) for r in plan.pull] + [(r, False) for r in plan.push]):
            if stop():
                raise Cancelled()
            if not pull and not may_push():
                left.append(rel)
                continue
            src_dir, dst_dir = (remote_dir, local_dir) if pull else (local_dir, remote_dir)
            src_map, dst_map = (plan.remote, plan.local) if pull else (plan.local, plan.remote)
            backups = backup_local if pull else backup_remote
            got = copy_file(safe_join(src_dir, rel), safe_join(dst_dir, rel), src_map[rel], dst_map.get(rel),
                            os.path.join(backups, rel) if backups else None, progress, stop)
            if got is None:
                left.append(rel)
                continue
            base[rel] = [got, src_map[rel]] if pull else [src_map[rel], got]
            if n % 200 == 199:
                save()
    finally:
        save()
    return left


def delete_files(rels, top, side, base, backup):
    """The user agreed to repeat deletions: move the files to the backup.
    side: which half of the base describes top (0 local, 1 remote)."""
    for rel in rels:
        path = safe_join(top, rel)
        if rel not in base or file_stat(path) != base[rel][side]:
            continue
        dest = os.path.join(backup, rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        os.replace(path, dest)
        base.pop(rel)
