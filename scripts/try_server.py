#!/usr/bin/env python3
"""A Kortopia server to try the app against, on this Mac: invented cards, a pretend sign-in provider, and https that can misbehave.

    scripts/try_server.py (--jar <path> | --image <image>) [--java <java 25>] [--port 18443] [--sets 250] [--cards 100] [--asian-cards 40] [--pictures 200] [--scan] [--history DAYS] [--group] [--no-rates] [--no-scans]

It needs Docker: the server's database is PostgreSQL in a container of its own, and with --image the server runs in one too.
The app uses https://localhost:<port> (trust the CA that is printed: xcrun simctl keychain <udid> add-root-cert <path>).
<port>+1 is the server, +2 the provider, +4 the database, +5 the provider's profile pictures (https), and +3 the control (plain http, GET, answers JSON):
/log /log/clear /person?name=mira|otto|nova|cancel| /mode?offline=1 | lose=N | cut=N | delay=MS | status=503&count=N (all with &path=) /mode/clear
/fingerprints/none (the server answers that it has none of the app's method, until /mode/clear)
/next-day?count= /prices?card=&version=&market= /expire-cursors /end-sessions?person= /portfolio?person= /portfolio/add?person=&card=&version=&count=
/portfolio/remove?person=&count= /portfolio/fill?person=&copies=&spread=
/portfolio/condition?person=&card=&condition=&count=
/portfolio/grading?person=&card=&company=&grade=&number=&count= grades the newest copies of a card, as another device does. An empty company takes the grading
away, from the graded ones. /portfolio?person= says of each graded copy the company and grade, and whether it has a number, but never the number. A server from before gradings refuses.
/portfolio/values?person= (all the days of cardmarket in EUR, which the server works out a moment after a change) With graded=1 it asks with graded=true.
/graded-price?card=&version=&company=&grade=&market=&ago= delivers a price for a graded card, from pokeinvest in USD unless source= and currency= say otherwise,
dated today or ago= whole days ago. Without version= it is the card's first version. Without market, or with an empty one, the price is taken away. low= may be added.
/graded-cards (what the server says it needs prices for) /graded-prices?person= (what the app now gets of prices for graded copies, all pages)
/graded/none (as a server from before these prices: it has no /portfolio/graded-prices and pays no attention to graded=true, until /mode/clear)
/rates?day=YYYY-MM-DD&DKK=&USD= /rates/none
/scans?person= /scans/delete?person= (as another device) /login?person= (the name and password)
/picture?person=&is=face|other|none|gone|html|huge|slow|error|moved|etag /picture/log /picture/log/clear
The first prices are dated 7 days ago, and /next-day moves on a day at a time, up to today. With --history they are DAYS ago, and every day up to today is
delivered before READY, about 2% of the prices moving each day, and all of them on the first day and today. A day is one in Central Europe, as for the server.
/portfolio/add, remove, condition, grading and fill take ago=DAYS (a fraction will do): the change is dated that long ago. With spread=DAYS, fill spreads the copies
evenly over that many days, ending there.
The exchange rates are invented, for today, and the server fetches none. With --history there are also rates for each weekday of it, and USD moves a little from day
to day, the same way in each run. With --no-rates there are none until /rates makes some. /rates saves the newest day's
rates with these changed, for that day or the one in day=, and answers what the app now gets. An empty rate, as in DKK=, removes it; /rates/none removes all.
The cards: --sets of --cards in English, and of --asian-cards 3 sets in Japanese, 2 in traditional and 1 in simplified Chinese. Some Japanese cards have
the artwork and number of a Chinese one, and some the artwork of an English one. The first --pictures English cards have a picture, and nearly all the
others. Prices are only for English and Japanese cards. The scanner's fingerprints are invented, so the app can fetch them, but recognises nothing.
With --scan the pictures look like cards, and the fingerprints are made from them with this checkout's cardtool, so that they can be scanned. That needs
Xcode, and takes a minute or so longer.
mira has a profile picture at the provider, so GET /api/v1/me says where it is; otto and nova have none. /picture changes what is at that address: other
is another picture, none takes the claim away (at the next sign-in, as every change of who has one), gone is 404, html a page, huge more than 10 MB without
a Content-Length, slow a byte a second, error 503, moved a redirect to the host 127.0.0.1, and etag has an ETag and answers 304. /picture/log has every
request for a picture with all its headers.
/scans is what the server has saved of a person's scans, and their replays. /log has the whole request of everything the app sent about scans. With --no-scans
the server takes none. mira can also open https://localhost:<port>/backoffice, where the page Scans is.
Runs until Ctrl-C, and then removes everything it started. Nothing in the data is real.
"""
import argparse, base64, colorsys, datetime, glob, gzip, hashlib, html, http.client, json, os, random, re, secrets, shutil, signal, socket, ssl, struct
import subprocess, sys, tempfile, threading, time, urllib.error, urllib.parse, urllib.request, uuid, zlib, zoneinfo
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PEOPLE = ("mira", "otto", "nova")  # nova has no user on the server
PICTURE_IS = ("face", "other", "none", "gone", "html", "huge", "slow", "error", "moved", "etag")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
METHOD = "vision2-crop1"  # how the app makes fingerprints
# Sets of each language beside English, and what their ids begin with.
ASIAN = (("ja", 3, "TR"), ("zh-tw", 2, "TR"), ("zh-cn", 1, "CTR"))
SHARED_ART = 10  # English cards with the artwork of Japanese ones
SYLLABLES = "ba be bi bo da de du fa fe go ka ki ko la le li lo ma me mi mo na ne no pa pe pi ra re ri ro sa se so ta te ti to va ve".split()
# What one euro is worth, invented, in the bank's currencies. Text, so that a number is written just as it is here. In alphabetical order, as the server has them.
RATES = dict(part.split("=") for part in ("AUD=1.7643 BRL=6.3418 CAD=1.6127 CHF=0.9342 CNY=8.2764 CZK=24.318 DKK=7.4612 EUR=1 GBP=0.8712 HKD=9.1267 HUF=389.45 "
    "IDR=19504.5 ILS=3.8124 INR=104.213 ISK=146.3 JPY=184.02 KRW=1689.34 MXN=21.0875 MYR=4.8231 NOK=11.803 NZD=2.0214 PHP=69.184 PLN=4.2278 RON=5.0913 SEK=10.921 "
    "SGD=1.5103 THB=37.862 TRY=49.876 USD=1.1734 ZAR=19.8345").split())
# What names and texts are made of.
LETTERS = {"ja": "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロ",
    "zh-tw": "龍鳳雲電風樂靈寶劍鐵馬鳥魚葉華陽陰飛戰愛夢樹島灣聲氣發", "zh-cn": "龙凤云电风乐灵宝剑铁马鸟鱼叶华阳阴飞战爱梦树岛湾声气发"}


def b64(data): return base64.urlsafe_b64encode(data).decode().rstrip("=")
def today(at=None):
    """The number of the day in Central Europe, as the server counts them. The zone is loaded here: the provider's container has none, and needs none."""
    there = datetime.datetime.fromtimestamp(time.time() if at is None else at, zoneinfo.ZoneInfo("Europe/Berlin"))
    return (there.date() - datetime.date(1970, 1, 1)).days
def day(number): return time.strftime("%Y-%m-%d", time.gmtime(number * 86400))
def now(ago=0): return int((time.time() - float(ago) * 86400) * 1000)


class Quiet(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *args): pass

    def reply(self, status, body, kind="application/json", headers=()):
        data = body if isinstance(body, bytes) else (body if kind.startswith("text/") else json.dumps(body)).encode()
        self.send_response(status)
        for name, value in (("Content-Type", kind), ("Content-Length", str(len(data))), *headers): self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def query(self):
        url = urllib.parse.urlsplit(self.path)
        return url.path, dict(urllib.parse.parse_qsl(url.query, keep_blank_values=True))


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64
    def handle_error(self, request, address): pass  # connections that are broken off are the point here


def serve(handler, port, host="127.0.0.1", context=None):
    server = Server((host, port), handler)
    # The handshake happens in the connection's own thread, so that one slow client doesn't hold the others up.
    if context: server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


# The pretend provider. Also runs alone in a container, so it takes everything from one dictionary.
def provider(config, port, host):
    issuer, codes, auto, pictured = f"http://localhost:{port}", {}, {"name": ""}, {"mira"}
    n, e, d = (int(config["key"][part], 16) for part in ("n", "e", "d"))
    size = (n.bit_length() + 7) // 8

    def sign(claims):
        text = b64(json.dumps({"alg": "RS256", "kid": "one"}).encode()) + "." + b64(json.dumps(claims).encode())
        digest = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(text.encode()).digest()
        padded = b"\x00\x01" + b"\xff" * (size - len(digest) - 3) + b"\x00" + digest
        return text + "." + b64(pow(int.from_bytes(padded, "big"), d, n).to_bytes(size, "big"))

    class Provider(Quiet):
        def do_GET(self):
            path, q = self.query()
            if path == "/.well-known/openid-configuration":
                return self.reply(200, {"issuer": issuer, "authorization_endpoint": issuer + "/authorize", "token_endpoint": issuer + "/token", "jwks_uri": issuer + "/keys",
                    "response_types_supported": ["code"], "subject_types_supported": ["public"], "id_token_signing_alg_values_supported": ["RS256"],
                    "token_endpoint_auth_methods_supported": ["client_secret_basic"]})
            if path == "/keys":
                return self.reply(200, {"keys": [{"kty": "RSA", "kid": "one", "use": "sig", "alg": "RS256",
                    "n": b64(n.to_bytes(size, "big")), "e": b64(e.to_bytes((e.bit_length() + 7) // 8, "big"))}]})
            if path == "/_person":
                auto["name"] = q.get("name", "")
                return self.reply(200, auto)
            if path == "/_picture":
                (pictured.add if q.get("claim") == "1" else pictured.discard)(q.get("name"))
                return self.reply(200, {"pictured": sorted(pictured)})
            if path != "/authorize" or q.get("client_id") != config["client"] or q.get("code_challenge_method") != "S256":
                return self.reply(400, {"error": "invalid_request"})
            choice = q.pop("choose", auto["name"])
            if not choice:
                link = lambda name, text: f'<a href="/authorize?{html.escape(urllib.parse.urlencode({**q, "choose": name}))}">{text}</a>'
                return self.reply(200, '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Try provider</title>'
                    "<style>body{font:18px -apple-system,sans-serif;max-width:22em;margin:2em auto;padding:0 1em;text-align:center}"
                    "a{display:block;margin:1em 0;padding:1em;border-radius:14px;background:#2563eb;color:#fff;text-decoration:none}a.no{background:#6b7280}</style>"
                    "<h1>Try provider</h1>" + "".join(link(name, "Sign in as " + name) for name in PEOPLE) + link("cancel", "Cancel").replace("<a ", '<a class="no" '),
                    "text/html; charset=utf-8")
            if choice in PEOPLE:
                code = secrets.token_urlsafe(24)
                codes[code] = (choice, q.get("nonce"), q.get("code_challenge"), q["redirect_uri"])
                back = {"code": code, "state": q.get("state", "")}
            else:
                back = {"error": "access_denied", "state": q.get("state", "")}
            self.reply(302, b"", "text/plain", [("Location", q["redirect_uri"] + "?" + urllib.parse.urlencode(back))])

        def do_POST(self):
            form = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()))
            basic = "Basic " + base64.b64encode(f"{config['client']}:{config['secret']}".encode()).decode()
            if self.path != "/token" or self.headers.get("Authorization") != basic: return self.reply(401, {"error": "invalid_client"})
            name, nonce, challenge, redirect = codes.pop(form.get("code"), (None,) * 4)
            if not name or b64(hashlib.sha256(form.get("code_verifier", "").encode()).digest()) != challenge or form.get("redirect_uri") != redirect:
                return self.reply(400, {"error": "invalid_grant"})
            claims = {"iss": issuer, "aud": config["client"], "sub": "try-" + name, "iat": int(time.time()), "exp": int(time.time()) + 300, "nonce": nonce,
                      "email": name + "@example.org", "email_verified": True, "preferred_username": name}
            if name in pictured: claims["picture"] = f"{config['pictures']}/people/{name}/picture"
            claims["groups"] = ["admins"] if name == "mira" else []
            if config["group"]: claims["groups"].append("others" if name == "nova" else "users")
            self.reply(200, {"access_token": secrets.token_urlsafe(16), "token_type": "Bearer", "expires_in": 300, "id_token": sign(claims)})

    serve(Provider, port, host)


def run(*command, timeout=60):
    done = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    if done.returncode: sys.exit(f"{' '.join(command[:3])}: {done.stderr[-2000:]}")
    return done.stdout


def certificates(folder):
    path = lambda name: os.path.join(folder, name)
    with open(path("openssl.cnf"), "w") as f:
        f.write("[req]\ndistinguished_name=dn\n[dn]\n[ca]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n"
                "[leaf]\nbasicConstraints=CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost,IP:127.0.0.1\n")
    new = ["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-sha256", "-config", path("openssl.cnf")]
    run(*new, "-x509", "-days", "800", "-extensions", "ca", "-subj", f"/CN=Kortopia try CA {secrets.token_hex(3)}", "-keyout", path("ca.key"), "-out", path("ca.pem"))
    run(*new, "-subj", "/CN=localhost", "-keyout", path("tls.key"), "-out", path("tls.csr"))
    run("openssl", "x509", "-req", "-sha256", "-days", "800", "-in", path("tls.csr"), "-CA", path("ca.pem"), "-CAkey", path("ca.key"), "-set_serial", "2",
        "-extfile", path("openssl.cnf"), "-extensions", "leaf", "-out", path("tls.pem"))
    run("openssl", "genrsa", "-out", path("oidc.key"), "2048")
    text = run("openssl", "rsa", "-in", path("oidc.key"), "-noout", "-text")
    part = lambda name: re.sub(r"[\s:]", "", re.search(name + r":\s*\n((?:[ \t]+[0-9a-f:]+\n)+)", text).group(1))
    return {"n": part("modulus"), "e": "10001", "d": part("privateExponent")}


def container(name, image, settings, *options, command=()):
    if subprocess.run(["docker", "image", "inspect", image], capture_output=True, timeout=60).returncode: run("docker", "pull", image, timeout=600)
    # The values are passed through the environment, so that the passwords aren't in the list of processes.
    start = subprocess.Popen(["docker", "run", "-d", "--name", name, *(part for key in settings for part in ("-e", key)), *options, image, *command],
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, env={**os.environ, **settings}, start_new_session=True)
    try: error = start.communicate()[1]
    except KeyboardInterrupt:  # Docker would go on without us, and the container come after it should have been removed.
        start.communicate()
        raise
    if start.returncode: sys.exit(f"docker run {image}: {error[-2000:]}")


def database(name, port, password, others):
    """PostgreSQL, the same version and settings as in the server's docker-compose.yml. The other ports are for the containers that share its network."""
    container(name, "postgres:18-alpine", {"POSTGRES_DB": "kortopia", "POSTGRES_USER": "kortopia", "POSTGRES_PASSWORD": password, "PGPORT": str(port),
        "POSTGRES_INITDB_ARGS": "--locale-provider=builtin --builtin-locale=C.UTF-8 --encoding=UTF8"},
        *(part for number in (port, *others) for part in ("-p", f"127.0.0.1:{number}:{number}")))
    begin = time.time()
    # With an address, because while it is being set up it only answers on its socket.
    while subprocess.run(["docker", "exec", name, "pg_isready", "-q", "-h", "127.0.0.1", "-U", "kortopia"], capture_output=True, timeout=60).returncode:
        if time.time() - begin > 90: sys.exit("The database didn't start:\n" + logs(name))
        time.sleep(0.2)


def logs(name):
    return subprocess.run(["docker", "logs", name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60).stdout[-4000:]


def java25(given):
    if given: return given
    for place in ("~/.gradle/jdks/*", "~/.gradle/jdks/*/*", "~/.local/share/mise/installs/java/*", "~/.sdkman/candidates/java/*"):
        for home in glob.glob(os.path.expanduser(place)):
            for folder in (home, home + "/Contents/Home"):
                try:
                    version = int(re.search(r'JAVA_VERSION="(\d+)', open(folder + "/release").read()).group(1))
                    if version >= 25 and os.path.exists(folder + "/bin/java"): return folder + "/bin/java"
                except (OSError, AttributeError): pass
    return "java"


# Invented cards, much as the server's own scripts/measure.py makes them.
def catalog(set_count, card_count, asian_count):
    pick = random.Random(1)
    word = lambda: "".join(pick.choice(SYLLABLES) for _ in range(pick.randint(2, 4))).capitalize()
    people = [f"{word()} {word()}" for _ in range(300)]
    sets = [{"id": f"en/gen{s}", "name": f"{word()} {word()}", "series": word(), "releaseDate": day(today() - 30 - 20 * s), "official": card_count} for s in range(set_count)]
    cards = [{
        "id": f"en/gen{s}-{n:03}", "set": f"en/gen{s}", "name": word() + pick.choice(["", "", " ex", " the Bold"]), "number": f"{n:03}", "printed": f"{n}/{card_count}", "position": n,
        "versions": pick.choice([["normal", "reverse"], ["normal", "reverse"], ["holo", "reverse"], ["holo"], ["normal"]]), "illustrator": pick.choice(people),
        "rarity": pick.choice(["Common", "Uncommon", "Rare"]), "references": [{"source": "cardmarket", "id": str(pick.randint(100000, 999999))}],
        "extra": {"hp": pick.randint(3, 30) * 10, "types": [word()], "attacks": [{"name": word(), "damage": 30, "effect": " ".join(word() for _ in range(12))}]},
    } for s in range(set_count) for n in range(1, card_count + 1)]
    # The odd ones: strange ids, a set that prints no size, a very long name, and cards without versions or a price.
    cards[1]["id"], cards[2]["id"] = "en/gen0-?", "en/odd-%3F"
    cards[3]["name"] = "The Exceedingly Long Named " + " ".join(word() for _ in range(14))
    del cards[4]["versions"]
    del sets[-1]["official"]
    for card in cards[-card_count:]: card["printed"] = card["number"]
    amounts = {(c["id"], v): int(pick.lognormvariate(4, 1.6)) + 2 for c in cards for v in c.get("versions", []) if c is not cards[5]}
    art = {c["id"]: c["id"] for c in cards}  # cards with the same artwork have the same here
    more_sets, more_cards, more_amounts = asian(asian_count)
    for card in more_cards:
        language, rest = card["id"].split("/")
        art[card["id"]] = "ja/" + rest if language == "zh-tw" and card["position"] <= asian_count // 2 else card["id"]
    for english, japanese in zip(cards[:min(SHARED_ART, card_count)], (c for c in more_cards if c["set"] == "ja/TR1a")):
        art[english["id"]] = japanese["id"]
    return pick, sets + more_sets, cards + more_cards, {**amounts, **more_amounts}, art


def asian(card_count):
    """Sets, cards and prices in the other languages. Their random numbers are their own, so that the English cards are the same however many there are."""
    pick = random.Random(2)
    sets, cards, amounts = [], [], {}
    for language, set_count, code in ASIAN if card_count else ():
        word = lambda: "".join(pick.choice(LETTERS[language]) for _ in range(pick.randint(3, 5) if language == "ja" else pick.randint(2, 3)))
        for s in range(set_count):
            set_id = f"{language}/{code}{s + 1}a"
            # Printed set sizes differ, as they mostly do, so that a number says which set it is. Japanese and Chinese ones of the same set are alike.
            official = card_count + 2 * s + (7 if language == "zh-cn" else 0)
            sets.append({"id": set_id, "name": word() + word(), "series": word(), "releaseDate": day(today() - 40 - 30 * s), "official": official})
            for n in range(1, card_count + 1):
                card = {"id": f"{set_id}-{n:03}", "set": set_id, "name": word(), "number": f"{n:03}", "position": n,
                        "versions": pick.choice([["normal"], ["holo"], ["normal", "reverse"]]), "rarity": pick.choice(["Common", "Uncommon", "Rare"])}
                cards.append(card)
                if language == "ja":
                    card["references"] = [{"source": "cardmarket", "id": str(pick.randint(100000, 999999))}]
                    amounts.update({(card["id"], version): int(pick.lognormvariate(4, 1.6)) + 2 for version in card["versions"]})
    return sets, cards, amounts


def picture(art, number, language):
    """A PNG of 480 x 670: a gradient and patches in the artwork's colours, the card's number in blocks, and a stripe in the language's colour."""
    wide, high, block = 480, 670, 30
    pick = random.Random(art)
    hue = pick.random()
    patches = [(pick.randrange(20, 300), pick.randrange(20, 180), pick.randrange(60, 160), pick.randrange(40, 100),
                bytes(pick.randrange(256) for _ in range(3))) for _ in range(5)]
    stripe = bytes(int(c * 255) for c in colorsys.hsv_to_rgb({"en": 0, "ja": 0.25, "zh-tw": 0.5, "zh-cn": 0.75}[language], 0.3, 1))
    font = "111101101101111 010110010010111 111001111100111 111001111001111 101101111001001 111100111001111 111100111101111 111001001001001 111101111101111 111101111001111".split()
    digits = number[-3:]
    rows = []
    for y in range(high):
        colour = bytes(int(c * 255) for c in colorsys.hsv_to_rgb(hue, 0.7, 0.95 - 0.5 * y / high))
        row = bytearray((stripe if 560 <= y < 590 else colour) * wide)
        for left, top, across, down, own in patches:
            if top <= y < top + down: row[left * 3:(left + across) * 3] = own * across
        line = (y - 260) // block
        if 0 <= line < 5:
            for i, digit in enumerate(digits):
                for x in range(3):
                    if font[int(digit)][line * 3 + x] == "1":
                        left = (wide - (len(digits) * 4 - 1) * block) // 2 + (i * 4 + x) * block
                        row[left * 3:(left + block) * 3] = b"\xff" * (block * 3)
        rows.append(b"\0" + bytes(row))
    return png(wide, high, rows)


def png_chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def png(wide, high, rows):
    """8 bits of red, green and blue; each row begins with its filter, 0."""
    header = png_chunk(b"IHDR", struct.pack(">IIBBBBB", wide, high, 8, 2, 0, 0, 0))
    return b"\x89PNG\r\n\x1a\n" + header + png_chunk(b"IDAT", zlib.compress(b"".join(rows))) + png_chunk(b"IEND", b"")


def portrait(name, other=False):
    """A profile picture of 300 x 300 in the person's colour: a smiling face, or for another one hills under a sun."""
    hue = (0.93, 0.55, 0.3)[PEOPLE.index(name)] + (0.5 if other else 0)
    rgb = lambda h, s, v: bytes(int(c * 255) for c in colorsys.hsv_to_rgb(h % 1, s, v))
    back, front, dark, light = rgb(hue, 0.65, 0.85), rgb(0.11, 0.45, 1), rgb(hue, 0.7, 0.25), rgb(0.14, 0.7, 1)
    near, far = rgb(hue + 0.3, 0.7, 0.45), rgb(hue + 0.3, 0.5, 0.65)
    inside = lambda x, y, cx, cy, r: (x - cx) ** 2 + (y - cy) ** 2 <= r * r
    def face(x, y):
        if inside(x, y, 112, 130, 14) or inside(x, y, 188, 130, 14) or (y > 172 and inside(x, y, 150, 160, 62) and not inside(x, y, 150, 160, 48)): return dark
        return front if inside(x, y, 150, 152, 108) else back
    def hills(x, y):
        if inside(x, y, 215, 390, 200): return near
        if inside(x, y, 70, 360, 190): return far
        return light if inside(x, y, 195, 90, 45) else back
    colour = hills if other else face
    return png(300, 300, [b"\0" + b"".join(colour(x, y) for x in range(300)) for y in range(300)])


def picture_host(port, context):
    """Where the provider keeps the profile pictures. Gives the settings of who's is what, and the log."""
    modes, log = {}, []

    class Pictures(Quiet):
        def log_request(self, code="-", size="-"):  # every answer begins here
            log.append({"method": self.command, "path": self.path, "headers": list(self.headers.items()), "status": int(code)})

        def do_GET(self):
            found = re.fullmatch(r"(/moved)?/people/(\w+)/picture", self.query()[0])
            if not found or found[2] not in PEOPLE: return self.reply(404, b"", "text/plain")
            moved, name = found[1], found[2]
            mode = "face" if moved else modes.get(name, "face")
            if mode in ("gone", "error"): return self.reply(404 if mode == "gone" else 503, b"", "text/plain")
            if mode == "html": return self.reply(200, "<!doctype html><title>Sign in</title><p>This is a page, and no picture.", "text/html; charset=utf-8")
            if mode == "moved": return self.reply(302, b"", "text/plain", [("Location", f"https://127.0.0.1:{port}/moved{self.path}")])
            data = portrait(name, mode == "other")
            headers = [("Cache-Control", "public, max-age=900")]
            if mode == "etag":
                tag = f'"{hashlib.sha256(data).hexdigest()[:16]}"'
                headers.append(("ETag", tag))
                if self.headers.get("If-None-Match") == tag:
                    self.send_response(304)
                    for header in headers: self.send_header(*header)
                    return self.end_headers()
            if mode not in ("huge", "slow"): return self.reply(200, data, "image/png", headers)
            if mode == "huge":  # still a picture, with 12 MB that readers skip, and its length is where the connection ends
                data = data[:-12] + png_chunk(b"juNk", bytes(12_000_000)) + data[-12:]
                headers.append(("Connection", "close"))
            else: headers.append(("Content-Length", str(len(data))))
            self.send_response(200)
            for header in [("Content-Type", "image/png"), *headers]: self.send_header(*header)
            self.end_headers()
            if mode == "huge": return self.wfile.write(data)
            for byte in data:
                self.wfile.write(bytes([byte]))
                time.sleep(1)

    serve(Pictures, port, context=context)
    return modes, log


def invented_fingerprint(art, card):
    """Not of any picture: 768 numbers for the artwork and 768 for the whole card, each with the length 1, in half precision."""
    def half(seed):
        pick = random.Random(seed)
        values = [pick.gauss(0, 1) for _ in range(768)]
        length = sum(v * v for v in values) ** 0.5
        return [v / length for v in values]
    return struct.pack("<1536e", *half("art " + art), *half("card " + card))


def drawn_pictures(folder, sets, cards, art):
    """card id -> PNG, drawn by try_pictures.swift."""
    wanted, official = [], {s["id"]: s.get("official") for s in sets}
    for number, card in enumerate(cards):
        language, pick = card["id"].split("/")[0], random.Random("text " + card["id"])
        if language == "en": text = lambda: " ".join("".join(pick.choice(SYLLABLES) for _ in range(pick.randint(1, 3))) for _ in range(4))
        else: text = lambda: "".join(pick.choice(LETTERS[language]) for _ in range(13))
        wanted.append({"file": f"{folder}/{number}.png", "language": language, "name": card["name"][:30], "lines": [text() for _ in range(4)],
                       "art": int.from_bytes(hashlib.sha256(art[card["id"]].encode()).digest()[:8], "big"),
                       "number": f"{card['number']}/{official[card['set']]:03}" if official[card["set"]] else card["number"]})
    os.mkdir(folder)
    with open(folder + "/cards.json", "w") as f: json.dump(wanted, f)
    run("swift", ROOT + "/scripts/try_pictures.swift", folder + "/cards.json", timeout=600)
    pictures = {}
    for card, one in zip(cards, wanted):
        with open(one["file"], "rb") as f: pictures[card["id"]] = f.read()
    return pictures


def build_cardtool():
    package = ROOT + "/Packages/CardScanner"
    print("Building cardtool...", flush=True)
    run("swift", "build", "-c", "release", "--package-path", package, "--product", "cardtool", timeout=900)
    return package + "/.build/release/cardtool"


def made_fingerprints(folder, cardtool, pictures):
    """checksum -> fingerprint of each picture, made by cardtool from these PNGs: checksum -> content. As scripts/scanner_data.py does it."""
    shared = os.path.expanduser(os.environ.get("KORTOPIA_SHARED") or "~/Library/Application Support/Kortopia")
    os.makedirs(shared, exist_ok=True)
    made, checksums = {}, sorted(pictures)
    # In lots, so that others that want to use Vision get their turn: cardtool holds the lock while it runs.
    for start in range(0, len(checksums), 500):
        work, lot = f"{folder}/{start}", checksums[start:start + 500]
        for part in ("images", ".build/catalog", "cards"): os.makedirs(f"{work}/{part}")
        os.symlink(os.path.realpath(shared) + "/.lock", work + "/.lock")
        for checksum in lot:
            with open(f"{work}/images/{checksum}.high.webp", "wb") as f: f.write(pictures[checksum])  # a PNG, whatever the name says
        # To the tool, a picture is a card of its own, and its checksum is the card's id.
        with open(work + "/.build/catalog/pictures.json", "w") as f:
            json.dump({"language": "pictures", "sets": [{"id": "0", "name": "", "releaseDate": "", "official": 0,
                "cards": [{"id": c, "name": "", "number": "", "versions": [], "refs": [c]} for c in lot]}]}, f)
        done = subprocess.run([cardtool, "index"], capture_output=True, text=True, timeout=1800,
                              env={**os.environ, "KORTOPIA_SHARED": work, "KORTOPIA_CARDDATA": work + "/cards"})
        if done.returncode: sys.exit("cardtool index: " + done.stderr[-2000:])
        with open(work + "/cards/pictures/0.prints", "rb") as f: prints = f.read()[16:]
        with open(work + "/cards/pictures/0.json") as f: refs = [ref for card in json.load(f)["cards"] for ref in card["refs"]]
        made.update({ref: prints[row * 3072:(row + 1) * 3072] for row, ref in enumerate(refs)})
    return made


class Kortopia:
    """What the script itself does with the server, past the proxy, so that it isn't in the log."""

    def __init__(self, port, sets, cards, amounts, pick, history=None):
        self.base, self.pick, self.sets, self.amounts = f"http://127.0.0.1:{port}", pick, sets, amounts
        self.cards = {c["id"]: c for c in cards}
        self.history = history
        self.day, self.keys, self.users = today() - (7 if history is None else history), {}, {}
        self.passwords = {name: secrets.token_urlsafe(16) for name in ("keeper", "mira", "otto")}
        self.lock = threading.Lock()

    def call(self, method, path, body=None, key=None, kind="application/json", headers=()):
        headers = {"Accept-Encoding": "gzip", **dict(headers)}
        if key: headers["Authorization"] = "Bearer " + key
        if body is not None:
            if isinstance(body, list):
                body, kind = gzip.compress("\n".join(map(json.dumps, body)).encode()), "application/x-ndjson"
                headers["Content-Encoding"] = "gzip"
            elif isinstance(body, dict): body = json.dumps(body).encode()
            headers["Content-Type"] = kind
        try:
            with urllib.request.urlopen(urllib.request.Request(self.base + "/api/v1" + path, body, headers, method=method), timeout=300) as answer:
                data, answered = answer.read(), answer.headers.get("Content-Type", "")
                if answer.headers.get("Content-Encoding") == "gzip": data = gzip.decompress(data)
        except urllib.error.HTTPError as error:
            data = error.read()
            if error.headers.get("Content-Encoding") == "gzip": data = gzip.decompress(data)
            raise Refused(error.code, f"{method} {path}: {error.code} {data[:300].decode(errors='replace')}")
        if "ndjson" in answered: return [json.loads(line) for line in data.splitlines() if line]
        return json.loads(data) if data else None

    def key(self, login):
        if login not in self.keys:
            self.keys[login] = self.call("POST", "/auth/sign-in", {"login": login, "password": self.passwords[login], "device": "try-script"})["key"]
        return self.keys[login]

    def as_user(self, login, method, path, body=None):
        if login not in self.passwords: raise Refused(404, f"There is no user for '{login}'")
        try: return self.call(method, path, body, self.key(login))
        except Refused as error:
            if error.status != 401: raise
            del self.keys[login]
            return self.call(method, path, body, self.key(login))

    def deliver(self, path, lines):
        answer = self.call("POST", path, lines, self.sync_key)
        # When more than a tenth is refused, call has already raised. Refused, so that the control answers with it too.
        if answer["refusedCount"]: raise Refused(422, f"{path}: {answer['refusedCount']} refused: {answer['refused'][:3]}")
        return answer

    def price_lines(self, keys=None):
        return [{"card": c, "version": v, "market": self.amounts[c, v], "low": self.amounts[c, v] * 6 // 10} for c, v in (keys or self.amounts)]

    def send_prices(self, lines, source="cardmarket", currency="EUR"):
        return self.deliver(f"/ingest/prices?source={source}&currency={currency}&day={day(self.day)}", lines)

    def fill(self, pictures, art, folder, cardtool=None):
        for name in ("mira", "otto"):
            self.users[name] = self.as_user("keeper", "POST", "/admin/users", {"username": name, "email": name + "@example.org", "password": self.passwords[name]})["id"]
        self.sync_key = self.as_user("keeper", "POST", "/admin/sync-keys", {"name": "try"})["key"]
        cards = list(self.cards.values())
        self.deliver("/ingest/sets", self.sets)
        self.deliver("/ingest/cards", cards)
        english = [c for c in cards if c["id"].startswith("en/")]
        other = [{"card": c["id"], "version": c["versions"][0], "market": 199, "low": 120} for c in english[6:40] if c.get("versions")]
        self.send_prices(self.price_lines())
        self.send_prices(other, "tcgplayer", "USD")
        while self.history is not None and self.day < today():  # only prices, and few of them, so that years are quick
            self.day += 1
            moved = self.move(self.pick.sample(list(self.amounts), max(1, len(self.amounts) // 50)))
            last = self.day == today()
            self.send_prices(self.price_lines(None if last else moved))
            if last: self.send_prices(other, "tcgplayer", "USD")
        # A few of the others have none.
        chosen = english[:pictures] + [c for c in cards if not c["id"].startswith("en/") and c["position"] % 13 != 7]
        if cardtool: drawn = drawn_pictures(folder + "/drawn", self.sets, chosen, art)
        else: drawn = {c["id"]: picture(art[c["id"]], c["number"], c["id"].split("/")[0]) for c in chosen}
        checksums = {card: hashlib.sha256(content).hexdigest() for card, content in drawn.items()}
        for start in range(0, len(chosen), 100):
            boundary, body = secrets.token_hex(16), bytearray()
            for number, card in enumerate(chosen[start:start + 100], start + 1):
                body += f'--{boundary}\r\nContent-Disposition: form-data; name="large:{card["id"]}"; filename="{number}.png"\r\nContent-Type: image/png\r\n\r\n'.encode()
                body += drawn[card["id"]] + b"\r\n"
            body += f"--{boundary}--\r\n".encode()
            answer = self.call("POST", "/ingest/images", bytes(body), self.sync_key, "multipart/form-data; boundary=" + boundary)
            if answer["refusedCount"]: sys.exit(f"Pictures: {answer['refused'][:3]}")
        if cardtool: made = made_fingerprints(folder + "/scanner", cardtool, {checksums[card]: content for card, content in drawn.items()})
        prints = {c["id"]: made[checksums[c["id"]]] if cardtool else invented_fingerprint(art[c["id"]], c["id"]) for c in chosen}
        for start in range(0, len(chosen), 2000):
            self.deliver("/ingest/fingerprints?method=" + METHOD, [{"card": c["id"], "fingerprints": [
                {"picture": checksums[c["id"]], "data": base64.b64encode(prints[c["id"]]).decode()}]} for c in chosen[start:start + 2000]])
        return len(chosen)

    def move(self, keys):
        for key in keys: self.amounts[key] = max(2, int(self.amounts[key] * self.pick.uniform(0.9, 1.12)) + 1)
        return keys

    def next_day(self):
        self.day = min(self.day + 1, today())
        moved = self.move([key for key in self.amounts if self.pick.random() < 0.5])
        changed = self.pick.sample(list(self.cards.values()), min(5, len(self.cards)))
        for card in changed: card["name"] = card["name"][:190] + " II"
        self.deliver("/ingest/cards", changed)
        self.send_prices(self.price_lines())
        return {"day": day(self.day), "pricesMoved": len(moved), "cardsChanged": [c["id"] for c in changed]}

    def price(self, card, version, market):
        if card not in self.cards: raise Refused(404, "There is no such card")
        self.amounts[card, version] = int(market)
        return self.send_prices(self.price_lines([(card, version)]))

    def graded_price(self, card, version, company, grade, market, low, source, currency, ago):
        if card not in self.cards: raise Refused(404, "There is no such card")
        line = {"card": card, "version": version if version is not None else (self.cards[card].get("versions") or [""])[0], "company": company, "grade": grade}
        if market: line.update({"market": int(market), **({"low": int(low)} if low else {})})
        return self.deliver("/ingest/graded-prices?" + urllib.parse.urlencode({"source": source, "currency": currency, "day": day(today() - ago)}), [line])

    def graded_cards(self): return self.call("GET", "/ingest/graded-cards", key=self.sync_key)

    def graded_prices(self, person):
        found, cursor = [], None
        while True:
            page = self.as_user(person, "GET", "/portfolio/graded-prices" + ("?" + urllib.parse.urlencode({"cursor": cursor}) if cursor else ""))
            found, cursor = found + page["prices"], page["cursor"]
            if not page["more"]: return found

    def end_sessions(self, person):
        if person not in self.users: raise Refused(404, f"There is no user for '{person}'")
        for disabled in (True, False): self.as_user("keeper", "PATCH", "/admin/users/" + self.users[person], {"disabled": disabled})
        self.keys.pop(person, None)
        return {"ended": person}

    def copies(self, person):
        found, cursor = [], None
        while True:
            page = self.as_user(person, "POST", "/portfolio/sync", {"changes": [], **({"cursor": cursor} if cursor else {})})
            found, cursor = found + page["copies"], page["cursor"]
            if not page["more"]: return found

    def portfolio(self, person):
        copies, counts = self.copies(person), {}
        for copy in copies:
            key = f"{copy['card']['id']} {copy['version']}"
            counts[key] = counts.get(key, 0) + 1
        graded = [{"card": c["card"]["id"], "version": c["version"], "company": c["grading"]["company"], "grade": c["grading"]["grade"],
                   "hasNumber": bool(c["grading"].get("number"))} for c in copies if c.get("grading")]
        return {"copies": len(copies), "cards": counts, "graded": graded}

    def change(self, person, changes):
        refused = []
        for start in range(0, len(changes), 5000): refused += self.as_user(person, "POST", "/portfolio/sync", {"changes": changes[start:start + 5000]})["refused"]
        return {"sent": len(changes), "refused": refused[:5]}

    def addition(self, card_id, version, ago=0):
        card = self.cards.get(card_id)
        if not card: raise Refused(404, "There is no such card")
        versions = card.get("versions", [])
        saved = {"id": card_id, "name": card["name"], "number": card.get("printed", card["number"]), "setID": card["set"].split("/", 1)[1],
                 "setName": next(s["name"] for s in self.sets if s["id"] == card["set"]), "versions": versions}
        return {"id": str(uuid.uuid4()), "type": "add", "copy": str(uuid.uuid4()), "version": version if version is not None else (versions or [""])[0], "card": saved, "at": now(ago)}

    def newest(self, person, count, card=None, graded=False):
        found = (c for c in self.copies(person) if card in (None, c["card"]["id"]) and (not graded or c.get("grading")))
        return sorted(found, key=lambda c: (c["addedAt"], c["id"]), reverse=True)[:count]  # the same ones every time, also when added at once

    def condition(self, person, card, condition, count, ago=0):
        return self.change(person, [{"id": str(uuid.uuid4()), "type": "change", "copy": c["id"], "condition": condition, "at": now(ago)} for c in self.newest(person, count, card)])

    def grading(self, person, card, company, grade, number, count, ago=0):
        given = {"company": company, **({"grade": grade} if company else {}), **({"number": number} if company and number else {})}
        return self.change(person, [{"id": str(uuid.uuid4()), "type": "change", "copy": c["id"], "grading": given, "at": now(ago)} for c in self.newest(person, count, card, graded=not company)])

    def remove(self, person, count, card=None, ago=0):
        copies = self.newest(person, count, card)
        return self.change(person, [{"id": str(uuid.uuid4()), "type": "remove", "copy": c["id"], "at": now(ago)} for c in copies])

    def fill_portfolio(self, person, copies, ago=0, spread=0):
        ids = list(self.cards)
        return self.change(person, [self.addition(random.choice(ids), None, ago + spread * (number + 1) / copies) for number in range(copies)])

    def sql(self, text):
        return run("docker", "exec", self.database, "psql", "-U", "kortopia", "-d", "kortopia", "-qtAX", "-v", "ON_ERROR_STOP=1", "-c", text).strip()

    def save_rates(self, number, rates, history=0):
        """The rates of a day, and with history of the weekdays that many days back, from the one on or before the first of them. USD walks away from the day's."""
        days, walk, usd, back = [(number, rates)], random.Random(3), float(rates["USD"]), 0
        while history and (back < history or days[-1][0] > number - history):
            back += 1
            if (number - back + 3) % 7 >= 5: continue  # a weekend: the bank has none. Day 0 was a Thursday.
            usd *= walk.uniform(0.996, 1.004)
            days.append((number - back, {**rates, "USD": f"{usd:.4f}"}))
        rows = ",".join(f"({when:d}, '{{" + ",".join(f'"{code}":{rate}' for code, rate in sorted(own.items())) + "}')" for when, own in days)
        self.sql(f"INSERT INTO exchange_rate (day, rates) VALUES {rows} ON CONFLICT (day) DO UPDATE SET rates = excluded.rates")

    def rates(self, changes):
        if changes:
            changes = dict(changes)
            wanted = changes.pop("day", None)
            for code, rate in changes.items():
                if not re.fullmatch("[A-Z]{3}", code): raise Refused(400, f"'{code}' is no currency")
                if rate and not (re.fullmatch(r"[0-9]{1,9}(\.[0-9]{1,9})?", rate) and float(rate) > 0): raise Refused(400, f"'{rate}' is no rate")
            newest = self.sql("SELECT day, rates FROM exchange_rate ORDER BY day DESC LIMIT 1")
            number, text = newest.split("|", 1) if newest else (today(), None)
            saved = json.loads(text, parse_int=str, parse_float=str) if text else dict(RATES)
            if wanted is not None:
                if not re.fullmatch("[0-9]{4}-[0-9]{2}-[0-9]{2}", wanted): raise Refused(400, f"'{wanted}' is no day")
                number = (datetime.date.fromisoformat(wanted) - datetime.date(1970, 1, 1)).days
            self.save_rates(int(number), {code: rate for code, rate in {**saved, **changes}.items() if rate})
        return self.as_user("keeper", "GET", "/rates")

    def no_rates(self):
        self.sql("DELETE FROM exchange_rate")
        return {"ok": True}

    def scans(self, person):
        if person not in self.users: raise Refused(404, f"There is no user for '{person}'")
        def rows(table, order): return json.loads(self.sql(f"SELECT coalesce(json_agg(t ORDER BY {order}), '[]') FROM {table} t WHERE user_id = '{self.users[person]}'"))
        return {**self.as_user(person, "GET", "/me/scans"), "saved": rows("scan", "scanned_at"), "replays": rows("scan_replay", "received_at")}

    def values(self, person, graded=False):
        found, cursor = {}, None
        while True:
            query = {**({"graded": "true"} if graded else {}), **({"cursor": cursor} if cursor else {})}
            page = self.as_user(person, "GET", "/portfolio/values" + ("?" + urllib.parse.urlencode(query) if query else ""))
            found.update({d["day"]: d for d in page["days"] if (d["source"], d["currency"]) == ("cardmarket", "EUR")})
            cursor = page["cursor"]
            if not page["more"]: break
        keys = ("day", "value", "fromPrices", "fromCards", "copies", "unpriced", *(("graded",) if graded else ()))
        return [{key: found[when].get(key) for key in keys} for when in sorted(found)]


class Refused(Exception):
    def __init__(self, status, text):
        super().__init__(text)
        self.status = status


def proxy_and_control(port, server, kortopia, context):
    log, modes, lock = [], {}, threading.Lock()
    pictures, picture_log = picture_host(port + 5, context)

    def take(mode, path):
        """The mode's setting, if it is on for this path; counts down those that are for a number of requests."""
        with lock:
            found = modes.get(mode)
            if not found or found["path"] not in path or found["count"] == 0: return None
            found["count"] -= 1
            return found

    class Proxy(Quiet):
        timeout = 300

        def drop(self):
            self.close_connection = True
            try: self.connection.shutdown(socket.SHUT_RDWR)
            except OSError: pass

        def forward(self):
            start, path = time.perf_counter(), self.path.split("?")[0]
            if modes.get("offline"): return self.drop()
            if "chunked" in self.headers.get("Transfer-Encoding", ""):
                body = b""
                while True:
                    length = int(self.rfile.readline().split(b";")[0], 16)
                    body += self.rfile.read(length)
                    self.rfile.readline()
                    if not length: break
            else: body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            entry = {"method": self.command, "path": self.path, "status": 0, "sent": 0, "received": len(body)}
            if "/me/scans" in path and body: entry["body"] = body.decode(errors="replace")

            def done(status, sent, **more):
                entry.update(status=status, sent=sent, ms=round((time.perf_counter() - start) * 1000), **more)
                with lock: log.append(entry)

            if path.endswith("/changes/fingerprints") and take("no-fingerprints", path):
                # A method that no server has, so that the answer is the server's own.
                self.path = re.sub(r"method=[^&]*", "method=none", self.path)
            if take("no-graded", path):
                # An address that no server has, so that the answer is the server's own 404, and the values without the parameter, which an older server ignores.
                if path.endswith("/portfolio/graded-prices"): self.path = self.path.replace("/graded-prices", "/graded-prices-none")
                if path.endswith("/portfolio/values"): self.path = re.sub(r"([?&])graded=true(&|$)", lambda m: m[1] if m[2] else "", self.path)
            delay = take("delay", path)
            if delay: time.sleep(delay["value"] / 1000)
            answer_with = take("status", path)
            if answer_with:
                status = answer_with["value"]
                data = json.dumps({"status": status, "code": "unavailable", "detail": "Set by the try server"}).encode()
                done(status, len(data), made=True)
                return self.reply(status, data, "application/problem+json")
            skip = {"connection", "keep-alive", "transfer-encoding", "content-length", "upgrade", "expect"}
            upstream = http.client.HTTPConnection("127.0.0.1", server, timeout=300)
            try:
                upstream.putrequest(self.command, self.path, skip_host=True, skip_accept_encoding=True)
                for name, value in self.headers.items():
                    if name.lower() not in skip: upstream.putheader(name, value)
                for name, value in (("X-Forwarded-Proto", "https"), ("X-Forwarded-Host", f"localhost:{port}"), ("X-Forwarded-For", self.client_address[0])):
                    upstream.putheader(name, value)
                if body or self.command in ("POST", "PUT", "PATCH"): upstream.putheader("Content-Length", str(len(body)))
                upstream.endheaders(body)
                answer = upstream.getresponse()
                data = answer.read()
            except (OSError, http.client.HTTPException):
                done(502, 0, made=True)
                return self.reply(502, b"", "text/plain")
            finally: upstream.close()
            if take("lose", path):
                done(answer.status, 0, lost=True)
                return self.drop()
            cut = take("cut", path) if data else None
            self.send_response_only(answer.status, answer.reason)
            for name, value in answer.getheaders():
                if name.lower() not in skip: self.send_header(name, value)
            if answer.status not in (204, 304): self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            part = data[:len(data) // 2] if cut else data
            if self.command != "HEAD": self.wfile.write(part)
            done(answer.status, len(part), **({"cut": True} if cut else {}))
            if cut: self.drop()

        do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = forward

    class Control(Quiet):
        def do_GET(self):
            path, q = self.query()
            try: self.reply(200, self.answer(path, q))
            except Refused as error: self.reply(error.status, {"error": str(error)})
            except (KeyError, ValueError) as error: self.reply(400, {"error": f"Missing or wrong: {error}"})

        def answer(self, path, q):
            if path == "/log":
                with lock: return list(log)
            if path in ("/log/clear", "/mode/clear"):
                with lock: (log if path == "/log/clear" else modes).clear()
                return {"ok": True}
            if path == "/picture/log": return list(picture_log)
            if path == "/picture/log/clear":
                picture_log.clear()
                return {"ok": True}
            if path == "/picture":
                person, wanted = q["person"], q["is"]
                if person not in PEOPLE or wanted not in PICTURE_IS: raise Refused(400, f"No such person or picture: {person}, {wanted}")
                if wanted != "none": pictures[person] = wanted
                with urllib.request.urlopen(f"http://127.0.0.1:{port + 2}/_picture?name={person}&claim={int(wanted != 'none')}", timeout=10) as answer:
                    return {"person": person, "is": wanted, **json.load(answer)}
            if path == "/fingerprints/none":
                with lock: modes["no-fingerprints"] = {"count": -1, "path": ""}
                return {"ok": True}
            if path == "/graded/none":
                with lock: modes["no-graded"] = {"count": -1, "path": ""}
                return {"ok": True}
            if path == "/mode":
                with lock:
                    where = q.get("path", "")
                    if "offline" in q: modes["offline"] = q["offline"] == "1"
                    for mode in ("lose", "cut"):
                        if mode in q: modes[mode] = {"count": int(q[mode]), "path": where}
                    if "delay" in q: modes["delay"] = {"count": -1, "path": where, "value": int(q["delay"])}
                    if "status" in q: modes["status"] = {"count": int(q.get("count", 1)), "path": where, "value": int(q["status"])}
                    return modes
            if path == "/person":
                with urllib.request.urlopen(f"http://127.0.0.1:{port + 2}/_person?" + urllib.parse.urlencode({"name": q.get("name", "")}), timeout=10) as answer:
                    return json.load(answer)
            with kortopia.lock:  # one change to the server at a time
                ago = float(q.get("ago", 0))
                if path == "/next-day": return [kortopia.next_day() for _ in range(max(1, int(q.get("count", 1))))][-1]
                if path == "/prices": return kortopia.price(q["card"], q.get("version", "normal"), q["market"])
                if path == "/expire-cursors":
                    kortopia.as_user("keeper", "POST", "/admin/expire-cursors")
                    return {"ok": True}
                if path == "/end-sessions": return kortopia.end_sessions(q["person"])
                if path == "/portfolio": return kortopia.portfolio(q["person"])
                if path == "/portfolio/add": return kortopia.change(q["person"], [kortopia.addition(q["card"], q.get("version"), ago) for _ in range(int(q.get("count", 1)))])
                if path == "/portfolio/remove": return kortopia.remove(q["person"], int(q.get("count", 1)), q.get("card"), ago)
                if path == "/portfolio/condition": return kortopia.condition(q["person"], q["card"], q.get("condition", ""), int(q.get("count", 1)), ago)
                if path == "/portfolio/grading": return kortopia.grading(q["person"], q["card"], q.get("company", ""), q.get("grade", ""), q.get("number", ""), int(q.get("count", 1)), ago)
                if path == "/portfolio/fill": return kortopia.fill_portfolio(q["person"], int(q.get("copies", 1000)), ago, float(q.get("spread", 0)))
                if path == "/portfolio/values": return kortopia.values(q["person"], q.get("graded") == "1")
                if path == "/graded-price": return kortopia.graded_price(q["card"], q.get("version"), q["company"], q["grade"], q.get("market"), q.get("low"),
                    q.get("source", "pokeinvest"), q.get("currency", "USD"), int(q.get("ago", 0)))
                if path == "/graded-cards": return kortopia.graded_cards()
                if path == "/graded-prices": return kortopia.graded_prices(q["person"])
                if path == "/scans": return kortopia.scans(q["person"])
                if path == "/scans/delete": return kortopia.as_user(q["person"], "DELETE", "/me/scans")
                if path == "/login": return {"login": q["person"], "password": kortopia.passwords[q["person"]]}
                if path == "/rates": return kortopia.rates(q)
                if path == "/rates/none": return kortopia.no_rates()
            raise Refused(404, "No such control address")

    serve(Proxy, port, context=context)
    serve(Control, port + 3)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    what = parser.add_mutually_exclusive_group(required=True)
    what.add_argument("--jar")
    what.add_argument("--image")
    what.add_argument("--provider-only", help=argparse.SUPPRESS)
    parser.add_argument("--java")
    for name, default in (("port", 18443), ("sets", 250), ("cards", 100), ("asian-cards", 40), ("pictures", 200)): parser.add_argument("--" + name, type=int, default=default)
    parser.add_argument("--scan", action="store_true", help="pictures that can be scanned, with fingerprints made from them")
    parser.add_argument("--history", type=int, metavar="DAYS", help="deliver the prices of every day from this long ago to today")
    parser.add_argument("--group", action="store_true", help="a group at the provider decides who may use the server")
    parser.add_argument("--no-rates", action="store_true", help="start without exchange rates")
    parser.add_argument("--no-scans", action="store_true", help="take in no results of scans")
    args = parser.parse_args()
    if args.provider_only:  # in the container: the settings are in a file
        config = json.load(open(args.provider_only))
        provider(config, config["port"], "0.0.0.0")
        threading.Event().wait()
    if args.sets < 1 or args.cards < 6: parser.error("at least 1 set and 6 cards")
    if args.asian_cards < 0: parser.error("--asian-cards can't be negative")
    if (args.history or 0) < 0: parser.error("--history can't be negative")
    port = args.port
    for used in range(port, port + 6):
        with socket.socket() as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try: probe.bind(("127.0.0.1", used))
            except OSError: sys.exit(f"Port {used} is in use")

    def stop(*_): raise KeyboardInterrupt
    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP): signal.signal(number, stop)
    folder, process, containers = os.path.realpath(tempfile.mkdtemp(prefix="kortopia-try-")), None, []
    try:
        config = {"client": "kortopia-try", "secret": secrets.token_hex(24), "group": args.group, "port": port + 2, "pictures": f"https://localhost:{port + 5}",
                  "key": certificates(folder)}
        print(f"CA {folder}/ca.pem", flush=True)
        cardtool = build_cardtool() if args.scan else None  # before anything is started, as it is what can fail
        pick, sets, cards, amounts, art = catalog(args.sets, args.cards, args.asian_cards)
        kortopia = Kortopia(port + 1, sets, cards, amounts, pick, args.history)
        settings = {"ADMIN_USERNAME": "keeper", "ADMIN_PASSWORD": kortopia.passwords["keeper"], "PUBLIC_URL": f"https://localhost:{port}",
                    "OIDC_MAIN_ISSUER": f"http://localhost:{port + 2}", "OIDC_MAIN_CLIENTID": config["client"], "OIDC_MAIN_CLIENTSECRET": config["secret"],
                    "OIDC_MAIN_NAME": "Try provider", "OIDC_MAIN_ADMINSGROUP": "admins", "DB_URL": f"jdbc:postgresql://localhost:{port + 4}/kortopia", "DB_USER": "kortopia",
                    "DB_PASSWORD": secrets.token_hex(24), "EXCHANGE_RATES": "false", "SCAN_RESULTS": str(not args.no_scans).lower(), **({"OIDC_MAIN_USERSGROUP": "users"} if args.group else {})}
        env = {"SERVER_PORT": str(port + 1), **{"KORTOPIA_" + name: value for name, value in settings.items()}}
        name = "kortopia-try-" + secrets.token_hex(4)
        containers.append(name + "-db")
        kortopia.database = name + "-db"
        database(name + "-db", port + 4, settings["DB_PASSWORD"], () if args.jar else (port + 1, port + 2))
        if args.jar:
            provider(config, port + 2, "127.0.0.1")
            mine = {k: v for k, v in os.environ.items() if not k.startswith(("KORTOPIA_", "SPRING_", "SERVER_", "JDK_JAVA"))}
            with open(folder + "/server.log", "wb") as out:
                process = subprocess.Popen([java25(args.java), "-jar", os.path.abspath(args.jar)], cwd=folder, stdout=out, stderr=subprocess.STDOUT, start_new_session=True,
                                           env={**mine, **env, "SERVER_ADDRESS": "127.0.0.1", "KORTOPIA_DATA_DIR": folder + "/data"})
        else:  # The server and the provider share the database's network, so that localhost is the same for all three.
            network = ("--network", f"container:{name}-db")
            with open(folder + "/provider.json", "w") as f: json.dump(config, f)
            containers.append(name)
            # Without the image's own check, which asks port 8080 and would call the container unhealthy.
            container(name, args.image, env, *network, "--no-healthcheck")
            containers.append(name + "-provider")
            container(name + "-provider", "python:3-alpine", {}, *network, "-v", os.path.abspath(__file__) + ":/try/try_server.py:ro",
                "-v", folder + "/provider.json:/try/provider.json:ro", command=("python", "-I", "/try/try_server.py", "--provider-only", "/try/provider.json"))
        begin = time.time()
        while True:
            try:
                urllib.request.urlopen(kortopia.base + "/actuator/health", timeout=2)
                break
            except (OSError, http.client.HTTPException):
                if time.time() - begin > 90 or (process and process.poll() is not None):
                    log = open(folder + "/server.log", errors="replace").read() if process else logs(name)
                    sys.exit("The server didn't start:\n" + log[-4000:])
                time.sleep(0.2)
        print("Delivering cards, prices, pictures and fingerprints...", flush=True)
        pictured = kortopia.fill(args.pictures, art, folder, cardtool)
        if not args.no_rates: kortopia.save_rates(today(), RATES, args.history or 0)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(folder + "/tls.pem", folder + "/tls.key")
        proxy_and_control(port, port + 1, kortopia, context)
        print(f"{len(sets)} sets, {len(cards):,} cards, {len(amounts):,} prices, {pictured} pictures with fingerprints. Control http://localhost:{port + 3}\n"
              f"READY https://localhost:{port}", flush=True)
        while not process or process.poll() is None: time.sleep(0.5)
        sys.exit("The server stopped, see " + folder + "/server.log:\n" + open(folder + "/server.log", errors="replace").read()[-4000:])
    except KeyboardInterrupt:
        pass
    finally:
        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP): signal.signal(number, signal.SIG_IGN)
        if process:
            process.terminate()
            try: process.wait(20)
            except subprocess.TimeoutExpired: process.kill(), process.wait()
        for name in reversed(containers):
            try: subprocess.run(["docker", "rm", "-f", "-v", name], capture_output=True, timeout=60)
            except (OSError, subprocess.TimeoutExpired): print("Couldn't remove the container " + name, file=sys.stderr)
        shutil.rmtree(folder, ignore_errors=True)
        print("Stopped and removed.", flush=True)


if __name__ == "__main__":
    main()
