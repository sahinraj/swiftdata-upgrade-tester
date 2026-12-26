"""Reject sensitive paths, binary payloads, links and common key formats in the index."""
import pathlib
import re
import subprocess
import sys

blocked = re.compile(
    r"(^|/)(\.env[^/]*|holdout|runs|_EXTERNAL_DATA|Backups|\.ssh|\.aws|xcuserdata|DerivedData|"
    r"GoogleService-Info.plist|credentials[^/]*|[^/]*\.(?:key|pem|p8|p12|"
    r"mobileprovision|xcresult|(?:sqlite|store|db)(?:-wal|-shm|-journal)?|sqlite3|log|zip|ipa|xcarchive))(/|$)", re.I
)
secrets = re.compile(
    rb"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{36,}|"
    rb"github_pat_[A-Za-z0-9_]{60,}|AKIA[A-Z0-9]{16}|sk-[a-zA-Z0-9_-]{32,}"
)
failed = False
entries = subprocess.check_output(["git", "ls-files", "--stage", "-z"])
for entry in entries.split(b"\0"):
    if not entry:
        continue
    meta, raw = entry.split(b"\t", 1)
    mode, blob, stage = meta.split()
    path = pathlib.Path(raw.decode())
    if mode not in (b"100644", b"100755") or stage != b"0" or blocked.search(str(path)):
        print("Prohibited entry:", repr(str(path)))
        failed = True
        continue
    size = int(subprocess.check_output(["git", "cat-file", "-s", blob]))
    if size > 1048576:
        print("File exceeds review limit:", repr(str(path)))
        failed = True
        continue
    data = subprocess.check_output(["git", "cat-file", "blob", blob])
    if b"\0" in data or secrets.search(data):
        print("Review binary or possible secret:", repr(str(path)))
        failed = True
sys.exit(int(failed))
