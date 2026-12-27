#!/bin/sh
# Fails if a card id that CardData had at <base-ref> is gone, or a version a card had: saved portfolios point to both.
[ $# -eq 1 ] || { echo "usage: $0 <base-ref>" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 2
exec python3 -I - "$1" <<'PY'
import glob, json, subprocess, sys

def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout

def versions(data):
    s = json.loads(data)
    return {f'{s["language"]}/{c["id"]}': set(c.get("versions") or []) for c in s["cards"]}

try:
    base = git("rev-parse", "--verify", "--quiet", "--end-of-options", sys.argv[1] + "^{commit}").decode().strip()
except subprocess.CalledProcessError:
    sys.exit(f"unknown ref: {sys.argv[1]}")
old = {}
for path in git("ls-tree", "-r", "-z", "--name-only", base, "--", "CardData").decode().split("\0"):
    if path.endswith(".json"):
        old.update(versions(git("show", f"{base}:{path}")))
new = {}
for path in glob.glob("CardData/*/*.json"):
    with open(path, "rb") as f:
        new.update(versions(f.read()))
missing = sorted(old.keys() - new.keys())
if missing:
    sys.exit(f"{len(missing)} card ids are gone:\n" + "\n".join(missing))
lost = [f"{i}: {', '.join(sorted(v - new[i]))}" for i, v in sorted(old.items()) if v - new[i]]
if lost:
    sys.exit(f"{len(lost)} cards have lost versions:\n" + "\n".join(lost))
print(f"all {len(old)} card ids from the base and their versions are still there ({len(new)} cards now)")
PY
