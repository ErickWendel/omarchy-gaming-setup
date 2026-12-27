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
import fcntl
import fnmatch
import hashlib
import json
import os
import stat
import tempfile
from collections import deque
from concurrent.futures import ThreadPoolExecutor

PART = ".omarchy-nas-part-"
CHUNK = 4 * 1024 * 1024
AHEAD = 8  # reads in flight: one at a time leaves the network idle while the disk writes
FICLONE = 0x40049409
# Written by the games on every run and useless on the other machine.
IGNORE = ("*.log", "*.dxvk-cache", "*.tmp", "*.dmp", "crash_logs/*", "*/crash_logs/*", PART + "*", "*/" + PART + "*")


class Unavailable(Exception):
    """A side cannot be read completely; syncing would guess."""


class Cancelled(Exception):
    pass


def ignored(rel, patterns):
    low = rel.lower()
    return any(fnmatch.fnmatchcase(low, p.lower()) for p in patterns)


class Files(dict):
    """{relative path: [size, mtime_ns]}. inodes: the same for the files that
    are hard links, so data stored once is counted and downloaded once (a mod
    manager's folder of links to the game is three times the game otherwise)."""

    def __init__(self, *args):
        super().__init__(*args)
        self.inodes = {}

    def total(self):
        return sum(v[0] for v in {self.inodes.get(r, r): v for r, v in self.items()}.values())


def scan(top, patterns=IGNORE):
    """The regular files under top, as Files."""
    out = Files()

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
                    if st.st_nlink > 1:
                        out.inodes[rel] = st.st_ino
        except OSError as err:
            raise Unavailable(f"cannot read {path}: {err.strerror}") from err

    walk(top, "")
    return out


def folders(top, patterns=IGNORE):
    """The folders under top, empty ones included, as relative paths."""
    out = []
    for path, names, _ in os.walk(top):
        rel = os.path.relpath(path, top)
        names[:] = [n for n in names if not os.path.islink(os.path.join(path, n))
                    and not ignored(os.path.normpath(os.path.join(rel, n)) + "/", patterns)]
        out += [os.path.normpath(os.path.join(rel, n)) for n in names]
    return out


def one_file(top, name):
    """Like scan, for a single file of a folder."""
    st = file_stat(os.path.join(top, name))
    return Files({name: st} if st and st[0] != "not a file" else {})


def file_stat(path):
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    except OSError as err:
        raise Unavailable(f"cannot read {path}: {err.strerror}") from err
    return [st.st_size, st.st_mtime_ns] if stat.S_ISREG(st.st_mode) else ["not a file", 0]


def clone(src, dst):
    """Make dst share src's blocks (btrfs, XFS). Unlike a hard link, a later
    write to one does not reach the other. False where it is not possible."""
    try:
        with open(src, "rb") as fs, open(dst, "wb") as fd:
            fcntl.ioctl(fd, FICLONE, fs.fileno())
        return True
    except OSError:
        return False


def can_clone(folder):
    with tempfile.NamedTemporaryFile(prefix=PART, dir=folder) as a, \
            tempfile.NamedTemporaryFile(prefix=PART, dir=folder) as b:
        a.write(b"x" * 4096)
        a.flush()
        return clone(a.name, b.name)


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

    def held(self, base):
        """{desktop inode: a local file that already has its data}"""
        inodes = getattr(self.remote, "inodes", {})
        return {i: r for r, i in inodes.items()
                if r in base and r in self.local and base[r] == [self.local[r], self.remote[r]]}

    def bytes(self, side, base=None):
        """What the copies take. With a base, hard links of the desktop count
        once, or not at all when the laptop has the data: apply clones them."""
        if side == "push":
            return sum(self.local[r][0] for r in self.push)
        if base is None:
            return sum(self.remote[r][0] for r in self.pull)
        inodes, held = getattr(self.remote, "inodes", {}), self.held(base)
        once = {inodes.get(r, r): self.remote[r][0] for r in self.pull}
        return sum(size for i, size in once.items() if i not in held)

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


def read_block(fd, offset, length):
    parts = []
    while length:
        part = os.pread(fd, length, offset)
        if not part:
            break
        parts.append(part)
        offset += len(part)
        length -= len(part)
    return b"".join(parts)


def read_ahead(fd, start, end):
    """The file's blocks in order, the next AHEAD of them already on their way."""
    if end - start <= CHUNK:
        yield read_block(fd, start, end - start)
        return
    pool, waiting = ThreadPoolExecutor(AHEAD), deque()
    try:
        for offset in range(start, end, CHUNK):
            waiting.append(pool.submit(read_block, fd, offset, min(CHUNK, end - offset)))
            if len(waiting) == AHEAD:
                yield waiting.popleft().result()
        while waiting:
            yield waiting.popleft().result()
    finally:
        pool.shutdown(cancel_futures=True)


def copy_file(src, dst, want_src, want_dst, backup=None, progress=lambda n: None, stop=lambda: False, twin=None):
    """Copy src over dst and return dst's new [size, mtime], or None when
    either side is no longer what the plan saw. An interrupted copy resumes.
    twin: a file beside dst with the same data, cloned instead when possible."""
    tag = hashlib.sha1(f"{os.path.basename(dst)}|{want_src}".encode()).hexdigest()[:20]
    part = os.path.join(os.path.dirname(dst), PART + tag)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if file_stat(src) != want_src:
        return None
    done = 0
    cloned = bool(twin) and clone(twin, part) and os.path.getsize(part) == want_src[0]
    try:
        done = os.lstat(part).st_size
    except FileNotFoundError:
        pass
    if done > want_src[0]:
        os.unlink(part)
        done = 0
    progress(0 if cloned else done)
    with open(src, "rb") as fs, open(part, "ab") as fd:
        if stop():
            raise Cancelled()
        blocks = read_ahead(fs.fileno(), done, want_src[0])
        try:
            for block in blocks:
                fd.write(block)
                progress(len(block))
                if stop():
                    raise Cancelled()
        finally:
            blocks.close()  # no read may outlive the open file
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
    left, inodes = [], getattr(plan.remote, "inodes", {})
    for rel in plan.drop:
        base.pop(rel, None)
    for rel in plan.adopt:
        base[rel] = [plan.local[rel], plan.remote[rel]]
    held = plan.held(base)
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
            twin = held.get(inodes.get(rel)) if pull else None
            if twin and (plan.remote[twin] != plan.remote[rel] or
                         file_stat(safe_join(local_dir, twin)) != base[twin][0]):
                twin = None
            got = copy_file(safe_join(src_dir, rel), safe_join(dst_dir, rel), src_map[rel], dst_map.get(rel),
                            os.path.join(backups, rel) if backups else None, progress, stop,
                            os.path.join(local_dir, twin) if twin else None)
            if got is None:
                left.append(rel)
                continue
            base[rel] = [got, src_map[rel]] if pull else [src_map[rel], got]
            if pull and rel in inodes:
                held[inodes[rel]] = rel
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
