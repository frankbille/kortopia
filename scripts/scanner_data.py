#!/usr/bin/env python3
"""The scanner's data for the checks of the scanner, on this Mac: the cards in all languages with their fingerprints, as the server gives them to the app.

    scripts/scanner_data.py [--sync-folder <folder>] [--sync <checkout>]

It asks no server. The cards and pictures are those that kortopia-sync has kept on this Mac, and its own code reads them, from the commit below.
The fingerprints are made here with this checkout's cardtool, so a change of how they are made can be tried before the server has any.

What it writes is in the shared folder, for all worktrees: `scanner/cards/<language>/<set>.json` and `.prints`, and `scanner/pictures`, links to
kortopia-sync's pictures. About 7 minutes the first time, and a quarter of a minute when nothing is new. Nothing of kortopia-sync's is changed.
"""
import argparse, concurrent.futures, json, os, shutil, subprocess, sys, tempfile
from pathlib import Path

SYNC = "https://github.com/frankbille/kortopia-sync"
COMMIT = "8b35788394f7a48bf15565a7e34af756384ea2d3"
LANGUAGES = ["en", "ja", "zh-tw", "zh-cn"]
ROOT = Path(__file__).resolve().parent.parent
SHARED = Path(os.environ.get("KORTOPIA_SHARED") or "~/Library/Application Support/Kortopia").expanduser()


def run(*command, **more):
    if subprocess.run(command, **more).returncode: sys.exit(f"This didn't work: {' '.join(map(str, command))}")


def code(checkout):
    """kortopia-sync's own code, which knows which picture is which card's."""
    if checkout is None:
        checkout = ROOT / ".build/kortopia-sync" / COMMIT[:12]
        if not (checkout / "kortopia_sync").is_dir():
            shutil.rmtree(checkout, ignore_errors=True)
            checkout.mkdir(parents=True)
            run("git", "init", "-q", checkout)
            run("git", "-C", checkout, "fetch", "-q", "--depth", "1", SYNC, COMMIT)
            run("git", "-C", checkout, "checkout", "-q", "FETCH_HEAD")
    sys.path.insert(0, str(checkout))
    sys.dont_write_bytecode = True


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sync-folder", type=Path, default=Path("~/Library/Application Support/kortopia-sync").expanduser(), help="where kortopia-sync keeps its pictures")
    parser.add_argument("--sync", type=Path, help="a checkout of kortopia-sync to use, in place of the fixed commit")
    args = parser.parse_args()
    kept = args.sync_folder / "tcgdex.tar.gz"
    if not kept.exists() or not (args.sync_folder / "pictures.json").exists():
        sys.exit(f"There are no cards and pictures in {args.sync_folder}. kortopia-sync's import puts them there: its README.md says how.")
    code(args.sync)
    from kortopia_sync import fingerprints, pictures, tcgdex

    print("Reading the cards...", flush=True)
    catalog = tcgdex.read(kept.read_bytes(), LANGUAGES)
    has = pictures.Pictures(args.sync_folder)  # only asked for what it has: nothing is fetched or written
    large = {}
    for card in catalog.cards:
        found = has.candidates(card["id"], card["set"], catalog.series[card["set"]], {})
        checksum = next((c for c in (has.checksum(f.source, f.large) for f in found) if c), None)
        if checksum: large[card["id"]] = checksum

    data = SHARED / "scanner"
    cards, links = data / "cards", data / "pictures"
    for folder in (cards, links, data / ".build/catalog"): folder.mkdir(parents=True, exist_ok=True)
    files = {c: has.file_of(c) for c in set(large.values())}
    for checksum, file in files.items():
        link = links / checksum
        if not link.is_symlink() or os.readlink(link) != str(file):
            link.unlink(missing_ok=True)
            link.symlink_to(file)

    # What cardtool makes the fingerprints from.
    sets = {s["id"]: {"id": s["id"].split("/")[1], "name": s["name"], "releaseDate": s.get("releaseDate", ""), "official": s.get("official", 0), "cards": []} for s in catalog.sets}
    for card in catalog.cards:
        line = {"id": card["id"].split("/")[1], "name": card["name"], "number": card["number"], "versions": card.get("versions", []), "refs": fingerprints.wanted(card["id"], large)}
        line.update({k: card[k] for k in ("printed", "illustrator", "reprinted", "stamped") if card.get(k)})
        sets[card["set"]]["cards"].append(line)
    known = {ref for path in cards.glob("*/*.json") if path.with_suffix(".prints").exists() for card in json.loads(path.read_bytes())["cards"] for ref in card["refs"]}
    for language in LANGUAGES:
        lines = [s for id_, s in sets.items() if id_.startswith(language + "/") and s["cards"]]
        (data / f".build/catalog/{language}.json").write_text(json.dumps({"language": language, "sets": lines}, ensure_ascii=False))

    run("swift", "build", "-c", "release", "--package-path", ROOT / "Packages/CardScanner", "--product", "cardtool")
    new = {c: files[c] for c in set(large.values()) if c not in known}
    print(f"{len(catalog.cards):,} cards, {len(large):,} with a picture, {len(new):,} pictures to make fingerprints of", flush=True)
    # cardtool looks for the pictures in `images`, and those that aren't TCGdex's are scaled first, as kortopia-sync does it.
    with tempfile.TemporaryDirectory(prefix="kortopia-scanner-") as work:
        work = Path(work)
        (work / "images").mkdir()
        (work / ".lock").symlink_to(SHARED / ".lock")
        names, parts = sorted(new), []
        for start in range(0, len(names), 2000): parts.append(names[start:start + 2000])
        for number, part in enumerate(parts):
            for checksum, file in fingerprints.as_the_app_has_them({c: links / c for c in part}, work / f"scaled{number}").items():
                (work / f"images/{checksum}.high.webp").symlink_to(Path(file).resolve())
        run(ROOT / "Packages/CardScanner/.build/release/cardtool", "index", "--allow-removal", env={**os.environ, "KORTOPIA_SHARED": str(work), "KORTOPIA_CARDDATA": str(cards)})
    shutil.rmtree(data / ".build")


if __name__ == "__main__":
    main()
