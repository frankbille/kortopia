#!/bin/sh
# Fails if a card id that CardData had at <base-ref> is gone: saved portfolios point to those ids.
[ $# -eq 1 ] || { echo "usage: $0 <base-ref>" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 2
exec python3 -I - "$1" <<'PY'
import glob, json, subprocess, sys

def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout

def ids(data):
    s = json.loads(data)
    return {f'{s["language"]}/{c["id"]}' for c in s["cards"]}

try:
    base = git("rev-parse", "--verify", "--quiet", "--end-of-options", sys.argv[1] + "^{commit}").decode().strip()
except subprocess.CalledProcessError:
    sys.exit(f"unknown ref: {sys.argv[1]}")
old = set()
for path in git("ls-tree", "-r", "-z", "--name-only", base, "--", "CardData").decode().split("\0"):
    if path.endswith(".json"):
        old |= ids(git("show", f"{base}:{path}"))
new = set()
for path in glob.glob("CardData/*/*.json"):
    with open(path, "rb") as f:
        new |= ids(f.read())
missing = sorted(old - new)
if missing:
    sys.exit(f"{len(missing)} card ids are gone:\n" + "\n".join(missing))
print(f"all {len(old)} card ids from the base are still there ({len(new)} now)")
PY
