"""Private, atomic local storage and HTTPS for the optional helpers."""
import fcntl
import json
import os
import stat
import tempfile
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from urllib.request import HTTPRedirectHandler, Request, build_opener

ROOT = Path.home() / ".config" / "focusbar"


def now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def prepare():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not stat.S_ISDIR(ROOT.lstat().st_mode):
        raise ValueError("Invalid data directory")
    ROOT.chmod(0o700)


def read(name, default=None):
    path = ROOT / name
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return default
    prepare()
    if not stat.S_ISREG(mode):
        raise ValueError("Expected regular file")
    if stat.S_IMODE(mode) != 0o600:
        path.chmod(0o600)
    text = path.read_text(encoding="utf-8")
    if name in ("config.json", "whoop.json") and not text.strip():
        return default
    return json.loads(text)


def save(name, value):
    prepare()
    fd, temp = tempfile.mkstemp(dir=ROOT)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as out:
            os.fchmod(fd, 0o600)
            json.dump(value, out, ensure_ascii=False, indent=2, allow_nan=False)
            out.write("\n")
        os.replace(temp, ROOT / name)
    finally:
        Path(temp).unlink(missing_ok=True)


@contextmanager
def lock(name=None):
    prepare()
    if name:
        fd = os.open(ROOT / name, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    else:
        fd = os.open(ROOT, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def request(url, headers, body=None, method=None):
    req = Request(url, data=body, headers=headers, method=method)
    with build_opener(NoRedirect).open(req, timeout=20) as reply:
        return json.load(reply)
