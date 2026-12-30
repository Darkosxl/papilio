"""Where things live. Nothing fetched is ever inside the repository."""
import contextlib, fcntl, os
from pathlib import Path
from zoneinfo import ZoneInfo

HOME = Path(os.environ.get("PAPILIO_HOME", Path.home() / ".local/share/papilio"))
DB = HOME / "papilio.db"
MEDIA = HOME / "media"
PDF = HOME / "pdf"
MODELS = HOME / "models"
NIGHTS = HOME / "nights"
TZ = ZoneInfo("Europe/Istanbul")


def ready():
    os.umask(0o077)     # his taste and other people's texts: for this user only
    for p in (HOME, MEDIA, PDF, MODELS, NIGHTS):
        p.mkdir(parents=True, exist_ok=True)
    for p in (HOME, MEDIA, PDF, NIGHTS):
        p.chmod(0o700)
    for p in HOME.glob("papilio.db*"):
        with contextlib.suppress(FileNotFoundError):    # SQLite takes -wal and -shm away when the last one closes
            p.chmod(0o600)


@contextlib.contextmanager
def working():
    """Held while a night runs: questions wait then, the morning goes first. The lock goes with the process, however it ends."""
    ready()
    with open(HOME / "night.lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_SH)
        yield


def at_work():
    with open(HOME / "night.lock", "w") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False
