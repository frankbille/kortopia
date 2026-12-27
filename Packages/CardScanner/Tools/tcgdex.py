#!/usr/bin/env python3
"""Download cards and images from TCGdex into the shared folder.

  tcgdex.py [--refresh]

Writes catalog/en.json, which is what `cardtool index` reads; any other source can write the same shape.
Card details are cached in cards/; --refresh fetches them again.
"""
import collections, concurrent.futures as cf, json, os, sys, time, urllib.error, urllib.parse, urllib.request

# To widen the app, add a TCGdex series id here and re-run scripts/update_cards.sh
SERIES = ["sv", "me"]
LANGUAGE = "en"

# These print a code and number ("SVP EN 045") instead of "045/198".
CODE_SETS = {"svp": "SVP", "mep": "MEP", "sve": "SVE", "mee": "MEE"}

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
API = f"https://api.tcgdex.net/v2/{LANGUAGE}/"
UA = {"User-Agent": "card-index-builder"}
SHARED = os.environ.get("KORTOPIA_SHARED") or os.path.expanduser("~/Library/Application Support/Kortopia")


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
        parts = [v.get("type", "normal")] + ([v["foil"]] if v.get("foil") else []) + stamps
        key = "-".join(parts).replace(" ", "-")
        if key not in keys:
            keys.append(key)
    return keys


def printed_key(set_, card):
    """What the number on the card reads as, in the form the app's text reader produces."""
    if not card["localId"].isdigit() or set_["id"] in ("30th-c", "mfb"):
        return None  # not known from TCGdex
    n = int(card["localId"])
    if set_["id"] in CODE_SETS:
        return f'{CODE_SETS[set_["id"]]} {n}'
    return f'{n}/{set_["cardCount"]["official"]}'


def main(refresh):
    images = os.path.join(SHARED, "images")
    for folder in ("images", "cards", "catalog"):
        os.makedirs(os.path.join(SHARED, folder), exist_ok=True)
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
        ids = [s["id"] for series in SERIES for s in get("series/" + series)["sets"]]
        sets = list(pool.map(lambda i: get("sets/" + i), ids))
        details = dict(pool.map(lambda i: (i, card_details(i, refresh)), [c["id"] for s in sets for c in s["cards"]]))
        catalog, jobs = [], []
        for s in sets:
            cards = []
            for c in s["cards"]:
                refs, printed = [], printed_key(s, c)
                if c.get("image"):
                    refs = [(c["id"], c["image"])]
                elif s["id"] == "30th-c":
                    originals = [get("cards/" + o) for o in CLASSIC_ORIGINALS[c["localId"]]]
                    refs = [(o["id"], o["image"]) for o in originals]
                    printed = printed_key(originals[0]["set"], originals[0])  # the reprint keeps the original's number
                jobs += refs
                cards.append({"id": c["id"], "name": c["name"], "number": c["localId"], "refs": [r for r, _ in refs],
                              "printed": printed, "versions": versions(details[c["id"]]), "image": c.get("image")})
            catalog.append({"id": s["id"], "name": s["name"], "releaseDate": s["releaseDate"],
                            "official": 0 if s["id"] in CODE_SETS else s["cardCount"]["official"], "cards": cards})
        list(pool.map(download, jobs))

    skipped = collections.Counter()
    for s in catalog:
        kept = []
        for c in s["cards"]:
            c["refs"] = [r for r in c["refs"] if os.path.exists(path(r))]
            if c["refs"] or (c["printed"] and "/" not in c["printed"]):
                kept.append(c)
            else:
                skipped[s["name"]] += 1
        s["cards"] = kept
    catalog = [s for s in catalog if s["cards"]]
    write(os.path.join(SHARED, "catalog", LANGUAGE + ".json"),
          json.dumps({"language": LANGUAGE, "sets": catalog}, ensure_ascii=False, indent=1).encode())
    print(f"{sum(len(s['cards']) for s in catalog)} cards in {len(catalog)} sets")
    print("left out (no image, no usable number):", dict(skipped) or "none")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args not in ([], ["--refresh"]):
        sys.exit(__doc__)
    main(bool(args))
