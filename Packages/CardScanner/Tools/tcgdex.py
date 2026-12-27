#!/usr/bin/env python3
"""Download cards and images from TCGdex into the shared folder.

  tcgdex.py [--refresh]

Writes .build/catalog/en.json, which is what `cardtool index` reads; any other source can write the same shape.
Card details are cached in cards/; --refresh fetches them again.
"""
import collections, concurrent.futures as cf, fcntl, json, os, re, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

sys.path.append(os.path.dirname(os.path.abspath(__file__)))  # -I leaves it out
import sources

# To widen the app, add a TCGdex series id here and re-run scripts/update_cards.sh
# Not tcgp, which is a digital game.
SERIES = ["sv", "me", "swsh", "sm", "mc", "xy", "bw", "col", "hgss", "pl", "dp", "tk", "pop", "ex", "ecard", "lc",
          "neo", "gym", "base", "misc"]
SKIPPED_SETS = {"jumbo"}  # another size
LANGUAGE = "en"

# Every card of these carries the anniversary stamp (the mouse head with "25" or "30"), and these single cards too.
# Elsewhere TCGdex says so itself, but for these it doesn't.
STAMPED_SETS = {"cel25", "cel25cc", "30th-c"}
STAMPED_CARDS = {"swshp-SWSH167"}
STAMPS = {"25th-celebration", "30th-anniversary"}

# These print a code and number ("SVP EN 045", "SWSH045") instead of "045/198".
CODE_SETS = {"svp": "SVP", "mep": "MEP", "sve": "SVE", "mee": "MEE", "swshp": "SWSH", "smp": "SM", "xyp": "XY",
             "bwp": "BW", "hgssp": "HGSS", "dpp": "DP"}
# These print only a number, which doesn't say which card it is.
BARE_NUMBER_SETS = {"basep", "np", "miscp"}
# Numbers with letters: "TG01/TG30", where the total counts the set's cards with those letters, or just "SL1".
LETTERS_WITH_TOTAL = {"TG", "GG", "SV", "RC", "H"}
LETTERS_ALONE = {"SL", "SH", "AR", "RT"}

# TCGdex has no images for the 30th Classic Collection. They are reprints, so the
# original printing's artwork is used as the reference image instead.
CLASSIC_ORIGINALS = {
    "001": ["base1-4"], "002": ["ex1-5"], "003": ["ex11-11"], "004": ["bw10-11"],
    "005": ["gym1-18"], "006": ["ex7-19"], "007": ["neo1-25"], "008": ["sm9-33"],
    "009": ["xy9-41"], "010": ["dp6-43"], "011": ["pl1-47"], "012": ["swsh4-50"],
    "013": ["sm4-57"], "014": ["base1-58"], "015": ["gym2-69"], "016": ["bw6-85"],
    "017": ["sm1-89"], "018": ["hgss4-94"], "019": ["hgss4-99"], "020": ["hgss4-100"],
    "021": ["bw3-92", "bw3-101"], "022": ["dp4-106"], "023": ["xy5-106", "xy5-156"],
    "024": ["neo4-106"], "025": ["ex10-108"], "026": ["swsh8-114"],
    "027": ["swsh9-123"], "028": ["swsh1-138"], "029": ["ecard2-149"], "030": ["sv02-203"],
}
# Where there are two originals, the reprint keeps the number of the first, except here.
CLASSIC_NUMBERED_AS = {"021": "bw3-101"}
API = f"https://api.tcgdex.net/v2/{LANGUAGE}/"
UA = {"User-Agent": "card-index-builder"}
SHARED = os.environ.get("KORTOPIA_SHARED") or os.path.expanduser("~/Library/Application Support/Kortopia")
# What this checkout's version of the tool makes of the answers. Not shared, so that a branch with other cards doesn't disturb the rest.
CATALOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../.build/catalog")


def alone():
    """Waits until no other worktree uses the shared folder. cardtool takes the same lock."""
    lock = open(os.path.join(SHARED, ".lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("waiting for another worktree to finish with the cards", flush=True)
        fcntl.flock(lock, fcntl.LOCK_EX)
    return lock  # held until the process ends


def fetch(url):
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=40) as r:
                return r.read()
        except Exception as e:
            if attempt == 3 or getattr(e, "code", None) == 404:
                raise
            time.sleep(1 + attempt * 2)


def get(path):
    return json.loads(fetch(API + urllib.parse.quote(path)))


def write(path, data):
    with open(path + ".part", "wb") as f:
        f.write(data)
    os.rename(path + ".part", path)


def card_details(card_id, refresh):
    path = os.path.join(SHARED, "cards", card_id + ".json")
    if not refresh and os.path.exists(path):
        with open(path, "rb") as f:
            return json.load(f)
    data = fetch(API + urllib.parse.quote("cards/" + card_id))
    write(path, data)
    return json.loads(data)


def versions(card):
    """E.g. ["normal", "reverse", "reverse-pokeball"], in TCGdex order. The price code uses the same rule."""
    detailed = card.get("variants_detailed")
    if detailed is None:
        flags = card.get("variants") or {}
        return [k for k in ("normal", "holo", "reverse") if flags.get(k)]
    keys = []
    for v in detailed:
        if v.get("size", "standard") != "standard":
            continue
        stamps = [s for s in v.get("stamp") or [] if s != "30th-anniversary"]
        subtype = v.get("subtype")
        parts = [v.get("type", "normal")] + ([v["foil"]] if v.get("foil") else [])
        parts += ([subtype] if subtype not in (None, "unlimited", "blue-border") else []) + stamps
        key = "-".join(parts).replace(" ", "-")
        if key not in keys:
            keys.append(key)
    return keys


def stamped(card):
    """Whether every printing of the card carries the anniversary stamp."""
    found = [v for v in card.get("variants_detailed") or [] if v.get("size", "standard") == "standard"]
    return (card["set"]["id"] in STAMPED_SETS or card["id"] in STAMPED_CARDS
            or bool(found) and all(STAMPS & set(v.get("stamp") or []) for v in found))


def marks(catalog, details):
    """Who drew each card whose name another card has too, and which cards are stamped."""
    times = collections.Counter(c["name"] for s in catalog for c in s["cards"])
    for c in (c for s in catalog for c in s["cards"]):
        if times[c["name"]] > 1 and (illustrator := details[c["id"]].get("illustrator")):
            c["illustrator"] = illustrator
        if stamped(details[c["id"]]):
            c["stamped"] = True


def printed_key(set_, card):
    """What the number on the card reads as, in the form the app's text reader produces."""
    number, code = card["localId"], CODE_SETS.get(set_["id"])
    if set_["id"] in BARE_NUMBER_SETS or set_["id"] in ("30th-c", "cel25cc", "mfb"):
        return None  # not known from TCGdex
    official = set_["cardCount"]["official"]
    if code:
        m = re.fullmatch(r"(?:%s)?(\d+)([ab]?)" % code, number)
        return m and f"{code} {int(m[1])}{m[2]}"
    if m := re.fullmatch(r"(\d+)([ab]?)", number):
        return f"{int(m[1])}{m[2]}/{official}"
    if m := re.fullmatch(r"([A-Z]+)(\d+)", number):
        if m[1] in LETTERS_ALONE:
            return f"{m[1]}{int(m[2])}"
        if m[1] in LETTERS_WITH_TOTAL:
            total = sum(1 for c in set_["cards"] if re.fullmatch(m[1] + r"\d+", c["localId"]))
            return f"{m[1]}{int(m[2])}/{m[1]}{total}"
    return None


def reprints(set_id):
    """Sets that mostly repeat cards of other sets."""
    return (set_id.startswith(("tk-", "pop")) or re.fullmatch(r"\d{4}[a-z]+", set_id) is not None
            or set_id in ("mfb", "base4", "lc", "xy12", "cel25cc", "30th-c"))


def reprinted(missing, sets, details):
    """Marks the cards that are printed again, with the same name, text and illustrator, in a set of reprints or as a card we
    have no picture of: their artwork alone doesn't say which of the two it is."""
    def key(card_id):
        d = details[card_id]
        if not d.get("illustrator"):
            return None
        return d["name"], d["illustrator"], d.get("hp"), tuple(a.get("name") for a in d.get("attacks") or [])

    cards = [(c, key(c["id"]), reprints(s["id"])) for s in sets for c in s["cards"]]
    times = collections.Counter(k for _, k, _ in cards)
    keys = {key(i) for i in missing} | {k for _, k, again in cards if again and times[k] > 1}
    for c, k, _ in cards:
        if c["refs"] and k is not None and k in keys:
            c["reprinted"] = True


def pictures(jobs, path):
    """The second source. A few requests at a time, and it is left alone as soon as it refuses."""
    refused = []

    def download(job):
        ref, (set_id, number) = job
        if refused:
            return
        url = f"https://images.pokemontcg.io/{set_id}/{urllib.parse.quote(number)}_hires.png"
        try:
            png = fetch(url)
        except urllib.error.HTTPError as e:
            if e.code in (401, 403, 429):
                refused.append(e.code)
            elif e.code != 404:
                raise
            return
        webp = subprocess.run(["magick", "png:-", "-resize", "600x825!", "-quality", "85", "webp:-"],
                              input=png, capture_output=True, check=True).stdout
        write(path(ref), webp)

    with cf.ThreadPoolExecutor(4) as pool:
        list(pool.map(download, [j for j in jobs if not os.path.exists(path(j[0]))]))
    if refused:
        print(f"images.pokemontcg.io refused ({refused[0]}); stopped asking it")


def main(refresh):
    images = os.path.join(SHARED, "images")
    for folder in (os.path.join(SHARED, "cards"), images, CATALOG):
        os.makedirs(folder, exist_ok=True)
    lock = alone()
    path = lambda ref: os.path.join(images, f"{ref}.high.webp")

    def download(job):
        ref, url = job
        if not os.path.exists(path(ref)):
            try:
                write(path(ref), fetch(url + "/high.webp"))
            except urllib.error.HTTPError as e:
                if e.code != 404:
                    raise  # a 404 means TCGdex lists an image that does not exist

    with cf.ThreadPoolExecutor(16) as pool:
        ids = [s["id"] for series in SERIES for s in get("series/" + series)["sets"] if s["id"] not in SKIPPED_SETS]
        sets = [s for s in pool.map(lambda i: get("sets/" + i), ids) if s["cards"]]
        details = dict(pool.map(lambda i: (i, card_details(i, refresh)), [c["id"] for s in sets for c in s["cards"]]))
        catalog, jobs, others = [], [], []
        by_id = {s["id"]: s for s in sets}
        for s in sets:
            cards = []
            for c in s["cards"]:
                refs, printed = [], printed_key(s, c)
                if c.get("image") and c["id"] not in sources.WRONG_PICTURES:
                    refs = [(c["id"], c["image"])]
                elif s["id"] == "30th-c":
                    originals = [get("cards/" + o) for o in CLASSIC_ORIGINALS[c["localId"]]]
                    refs = [(o["id"], o["image"]) for o in originals]
                    numbered = next((o for o in originals if o["id"] == CLASSIC_NUMBERED_AS.get(c["localId"])), originals[0])
                    printed = printed_key(numbered["set"], numbered)
                elif other := sources.pokemontcg(s["id"], c["localId"]):
                    refs = [(c["id"], None)]
                    others.append((c["id"], other))
                if s["id"] == "cel25cc":
                    original = details.get(sources.CLASSICS[int(c["localId"][2:]) - 1][1])
                    printed = original and printed_key(by_id[original["set"]["id"]], original)
                elif s["id"] == "xya":
                    base = by_id[sources.ALTERNATES[c["localId"]]]
                    printed = printed_key(base, c)
                jobs += [r for r in refs if r[1]]
                cards.append({"id": c["id"], "name": c["name"], "number": urllib.parse.unquote(c["localId"]), "refs": [r for r, _ in refs],
                              "printed": printed, "versions": versions(details[c["id"]]),
                              "image": None if c["id"] in sources.WRONG_PICTURES else c.get("image")})
            numberless = s["id"] in CODE_SETS or s["id"] in BARE_NUMBER_SETS
            catalog.append({"id": s["id"], "name": s["name"], "releaseDate": s["releaseDate"],
                            "official": 0 if numberless else s["cardCount"]["official"], "cards": cards})
        list(pool.map(download, jobs))
    pictures(others, path)

    skipped, missing, left_out = collections.Counter(), [], []
    for s in catalog:
        kept = []
        for c in s["cards"]:
            c["refs"] = [r for r in c["refs"] if os.path.exists(path(r))]
            if not c["refs"]:
                missing.append(c["id"])
            if c["refs"] or (c["printed"] and "/" not in c["printed"]):
                kept.append(c)
            else:
                skipped[s["name"]] += 1
                left_out.append(c["id"])
        s["cards"] = kept
    catalog = [s for s in catalog if s["cards"]]
    reprinted(left_out, catalog, details)
    marks(catalog, details)
    write(os.path.join(CATALOG, LANGUAGE + ".json"),
          json.dumps({"language": LANGUAGE, "sets": catalog}, ensure_ascii=False, indent=1).encode())
    print(f"{sum(len(s['cards']) for s in catalog)} cards in {len(catalog)} sets")
    print("left out (no image, no usable number):", dict(skipped) or "none")
    write(os.path.join(CATALOG, "missing-images.txt"), "".join(i + "\n" for i in sorted(missing)).encode())
    print(f"{len(missing)} cards without an image, listed in .build/catalog/missing-images.txt")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args not in ([], ["--refresh"]):
        sys.exit(__doc__)
    main(bool(args))
