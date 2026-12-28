"""Images of cards TCGdex has none of: first from images.pokemontcg.io, where which card is which was checked by name, and then from
CardCorpus. Why these two: docs/ARCHITECTURE.md."""
import functools, json, os

# TCGdex set id -> pokemontcg.io set id.
SETS = {
    "swsh4.5sv": "swsh45sv", "swsh9tg": "swsh9tg", "swsh10tg": "swsh10tg", "swsh11tg": "swsh11tg", "swsh12tg": "swsh12tg",
    "swsh12.5gg": "swsh12pt5gg", "cel25": "cel25", "swshp": "swshp", "smp": "smp", "xyp": "xyp", "bwp": "bwp", "hgssp": "hsp",
    "sm2": "sm2", "sm3.5": "sm35", "sm6": "sm6", "sm7.5": "sm75", "sm10": "sm10", "xy8": "xy8", "pl2": "pl2", "pop6": "pop6",
    "ecard2": "ecard2", "ecard3": "ecard3", "exu": "ex10", "bog": "bp", "svp": "svp", "sve": "sve",
    "2011bw": "mcd11", "2012bw": "mcd12", "2014xy": "mcd14", "2015xy": "mcd15", "2016xy": "mcd16", "2017sm": "mcd17",
    "2018sm": "mcd18", "2019sm": "mcd19", "2021swsh": "mcd21", "2022swsh": "mcd22",
    "dc1": "dc1", "ex14": "ex14", "sv03.5": "sv3pt5",
    "tk-ex-latia": "tk1a", "tk-ex-latio": "tk1b", "tk-ex-p": "tk2a", "tk-ex-m": "tk2b",
}

# Celebrations Classic Collection, CC001...: their picture there, and the card each one is a reprint of.
CLASSICS = [
    ("2_A", "base1-2"), ("4_A", "base1-4"), ("15_A", "base1-15"), ("73_A", "base1-73"), ("8_A", "base5-8"),
    ("15_B", "base5-15"), ("15_C", "gym2-15"), ("24_A", "basep-24"), ("20_A", "neo1-20"), ("66_A", "neo3-66"),
    ("9_A", "ex4-9"), ("86_A", "ex7-86"), ("88_A", "ex12-88"), ("93_A", "ex15-93"), ("17_A", "pop5-17"),
    ("15_D", "dp4-15"), ("109_A", "pl2-109"), ("145_A", "pl3-145"), ("107_A", "hgss1-107"), ("113_A", "bw1-113"),
    ("114_A", "bw1-114"), ("54_A", "bw4-54"), ("97_A", "xy1-97"), ("76_A", "xy6-76"), ("60_A", "sm2-60"),
]

# The alternate artworks TCGdex keeps in a set of their own: the set they are numbered in.
ALTERNATES = {"24a": "xy4", "28a": "g1", "54a": "xy10", "55a": "xy3", "92a": "xy6", "107a": "xy9"}


# TCGdex shows the alternate artwork ("28a") for these too.
WRONG_PICTURES = {"g1-28", "g1-73", "xy4-65", "xy6-92", "xy8-146", "xy10-43"}

# There is no picture of these anywhere, but another card has the same artwork. The scanner compares with that one, so that it is the number
# that tells them apart. Without it the other card would be taken for this one. The app shows no picture.
SAME_ARTWORK = {"mep-120": "mep-028"}

# TCGdex names somebody else than the card itself does. It matters here: the card has the artwork of DP 93, and the scanner takes two cards by
# different people for different artwork.
ILLUSTRATORS = {"tk-dp-m-5": "Ken Sugimori"}


def pokemontcg(set_id, number):
    """(set, number) at pokemontcg.io, or None."""
    if f"{set_id}-{number}" in WRONG_PICTURES:
        return set_id, number
    if set_id == "cel25cc":
        return "cel25c", CLASSICS[int(number[2:]) - 1][0]
    if set_id == "xya":
        return ALTERNATES[number], number
    if set_id not in SETS:
        return None
    if set_id in ("ecard2", "ecard3"):
        # "H01" is "H1" there, and the a and b printings of one card share its picture.
        number = "H" + str(int(number[1:])) if number[0] == "H" else number.rstrip("ab")
    if set_id in ("svp", "sve"):
        number = str(int(number))
    if set_id == "bwp" and number in ("BW04", "BW05"):
        number = "BW0" + number[2:]
    if set_id == "exu" and number == "%3F":
        number = "question"
    return SETS[set_id], number


@functools.cache
def cardcorpus():
    """TCGdex card id -> picture id at CardCorpus. Each picture was looked at before it got in the list. The ids are from CardCorpus
    (cardcorpus.com), licensed under CC BY 4.0."""
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "cardcorpus.json")) as f:
        return json.load(f)
