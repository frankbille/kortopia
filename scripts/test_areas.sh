#!/bin/sh
# Runs the package tests for the given areas, as printed by scripts/changed_areas.sh. Areas without tests are ignored.
# Usage: scripts/test_areas.sh <area...>
set -eu
cd "$(dirname "$0")/.."
areas=" $* " status=0 kit=""

has() { case $areas in *" $1 "*) ;; *) return 1;; esac; }
run() { "$@" || status=1; }

if has kit; then kit="--filter KortopiaKitTests"; fi
if has logic; then kit="$kit --filter AppLogicTests"; fi
if [ -n "$kit" ]; then run swift test --package-path Packages/KortopiaKit $kit; fi
# TEMPORARY: more runs, and what crashed.
for i in 1 2 3; do swift test --skip-build --package-path Packages/KortopiaKit --filter AppLogicTests > run$i.log 2>&1 || { echo "RUN $i FAILED"; status=1; }; grep -E "unexpected signal|Test run with" run$i.log | cut -c1-100; done
sleep 45
for f in "$HOME"/Library/Logs/DiagnosticReports/*.ips /Library/Logs/DiagnosticReports/*.ips; do [ -f "$f" ] && python3 -I - "$f" <<'Q'
import json, sys
head, body = open(sys.argv[1]).read().split("\n", 1)
r = json.loads(body); images = r["usedImages"]
print("CRASH", sys.argv[1].split("/")[-1], r.get("exception"), r.get("asi"), "threads", len(r["threads"]))
for n, t in enumerate(r["threads"]):
    if t.get("triggered") or n < 3:
        print("CRASH thread", n, t.get("name"), t.get("queue"), "TRIGGERED" if t.get("triggered") else "")
        for f in t["frames"][:60]: print("CRASH   ", images[f["imageIndex"]].get("name"), f.get("symbol", hex(f["imageOffset"])), f.get("sourceFile", ""), f.get("sourceLine", ""))
Q
done
exit $status
