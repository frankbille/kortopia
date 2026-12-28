#!/usr/bin/env python3
"""Which picture a card gets, with made-up sources instead of the network.   python3 -I test_tcgdex.py"""
import json, os, sys, tempfile, unittest, urllib.error

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
import sources, tcgdex

IMAGE = "https://assets.tcgdex.net/en/sv/svp/"


class PicturesTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        self.listed, self.unlisted = set(), set()  # numbers TCGdex has a picture of
        self.pokemontcg, self.asked = set(), []
        patched = {(tcgdex, "SHARED"): self.folder + "/shared", (tcgdex, "CATALOG"): self.folder + "/catalog",
                   (tcgdex, "CARD_DATA"): self.folder + "/CardData", (tcgdex, "SERIES"): ["sv"], (tcgdex, "fetch"): self.fetch,
                   (tcgdex, "webp"): lambda kind, picture: picture,
                   (sources, "SAME_ARTWORK"): {"svp-005": "svp-001"},
                   (sources, "cardcorpus"): lambda: {f"svp-00{n}": f"picture{n}" for n in (2, 3, 4)}}
        for (module, name), value in patched.items():
            self.addCleanup(setattr, module, name, getattr(module, name))
            setattr(module, name, value)
        self.addCleanup(setattr, tcgdex.OTHERS["cardcorpus"], "pause", tcgdex.OTHERS["cardcorpus"].pause)
        tcgdex.OTHERS["cardcorpus"].pause = 0
        os.makedirs(self.folder + "/CardData/en")

    def fetch(self, url):
        self.asked.append(url)
        numbers = [f"00{n}" for n in range(1, 6)]
        cards = [{"id": "svp-" + n, "localId": n, "name": "Card " + n} | ({"image": IMAGE + n} if n in self.listed else {}) for n in numbers]
        there = {IMAGE + n + "/high.webp" for n in self.listed | self.unlisted}
        there |= {f"https://images.pokemontcg.io/svp/{int(n)}_hires.png" for n in self.pokemontcg}
        there |= {f"https://img.cardcorpus.com/s1/960/picture{n}.avif" for n in (2, 3, 4)}
        if url in there:
            return url.encode()
        api = "https://api.tcgdex.net/v2/en/"
        answers = {api + "series/sv": {"sets": [{"id": "svp"}]},
                   api + "sets/svp": {"id": "svp", "name": "Promos", "releaseDate": "2023-01-01", "serie": {"id": "sv"},
                                      "cardCount": {"official": 5}, "cards": cards},
                   "https://assets.tcgdex.net/index.json": {"en": {"sv": {"svp": {n: ["normal"] for n in self.unlisted}}}}}
        answers |= {f"{api}cards/{c['id']}": c | {"set": {"id": "svp"}} for c in cards}
        if url in answers:
            return json.dumps(answers[url]).encode()
        raise urllib.error.HTTPError(url, 404, "Not Found", None, None)

    def update(self):
        """The cards after an update that is then committed: number -> (name of the picture, where it came from, address for the app)."""
        self.asked.clear()
        stdout, sys.stdout = sys.stdout, open(os.devnull, "w")
        try:
            tcgdex.main(False)
        finally:
            sys.stdout.close()
            sys.stdout = stdout
        with open(self.folder + "/catalog/en.json") as f:
            cards = json.load(f)["sets"][0]["cards"]
        self.commit(cards)
        return {c["number"]: (c["refs"], [self.picture(r) for r in c["refs"]], c["image"]) for c in cards}

    def commit(self, cards):
        with open(self.folder + "/CardData/en/svp.json", "w") as f:
            json.dump({"cards": [{k: v for k, v in c.items() if v is not None} for c in cards]}, f)

    def picture(self, name):
        with open(f"{self.folder}/shared/images/{name}.high.webp") as f:
            return f.read()

    def test_order_of_the_sources(self):
        self.listed, self.unlisted, self.pokemontcg = {"001"}, {"004"}, {"001", "002"}
        self.assertEqual(self.update(), {
            "001": (["svp-001"], [IMAGE + "001/high.webp"], IMAGE + "001"),
            "002": (["svp-002.pokemontcg"], ["https://images.pokemontcg.io/svp/2_hires.png"], None),
            "003": (["svp-003.cardcorpus"], ["https://img.cardcorpus.com/s1/960/picture3.avif"], None),
            "004": (["svp-004"], [IMAGE + "004/high.webp"], IMAGE + "004"),
            "005": (["svp-001"], [IMAGE + "001/high.webp"], None)})
        self.assertEqual([u for u in self.asked if "cardcorpus" in u], ["https://img.cardcorpus.com/s1/960/picture3.avif"])

    def test_a_better_source_wins_when_it_gets_the_picture(self):
        self.update()
        self.pokemontcg = {"003"}
        self.assertEqual(self.update()["003"], (["svp-003.pokemontcg"], ["https://images.pokemontcg.io/svp/3_hires.png"], None))
        self.listed, self.unlisted = {"002", "003"}, {"004"}
        cards = self.update()
        for n in ("002", "003", "004"):
            self.assertEqual(cards[n], ([f"svp-{n}"], [IMAGE + n + "/high.webp"], IMAGE + n))
        self.assertEqual(self.update(), cards)

    def test_tcgdex_also_wins_over_an_old_picture_with_the_plain_name(self):
        os.makedirs(self.folder + "/shared/images")
        with open(self.folder + "/shared/images/svp-002.high.webp", "w") as f:
            f.write("old")
        self.commit([{"id": "svp-002", "refs": ["svp-002"]}])
        self.assertEqual(self.update()["002"], (["svp-002"], ["old"], None))
        self.listed = {"002"}
        for _ in range(2):
            self.assertEqual(self.update()["002"], (["svp-002.tcgdex"], [IMAGE + "002/high.webp"], IMAGE + "002"))

    def test_a_listed_picture_that_is_not_there(self):
        self.listed = {"003"}
        there, tcgdex.fetch = tcgdex.fetch, lambda url: self.fetch(url if "assets.tcgdex.net/en" not in url else "missing")
        self.assertEqual(self.update()["003"], (["svp-003.cardcorpus"], ["https://img.cardcorpus.com/s1/960/picture3.avif"], None))
        tcgdex.fetch = there
        self.assertEqual(self.update()["003"][0], ["svp-003"])

    def test_a_card_with_the_artwork_of_another(self):
        self.listed = {"001"}
        self.assertEqual(self.update()["005"], (["svp-001"], [IMAGE + "001/high.webp"], None))
        self.listed = {"001", "005"}
        self.assertEqual(self.update()["005"], (["svp-005"], [IMAGE + "005/high.webp"], IMAGE + "005"))

    def test_without_the_list_of_pictures_the_known_ones_stay(self):
        self.unlisted = {"004"}
        cards = self.update()
        tcgdex.fetch = lambda url: self.fetch(url.replace("index.json", "gone"))
        self.assertEqual(self.update(), cards)


if __name__ == "__main__":
    unittest.main(warnings="ignore")
