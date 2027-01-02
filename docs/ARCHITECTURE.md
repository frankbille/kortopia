# Architecture

Native SwiftUI app (iOS/iPadOS 26.1+, Swift 6) that recognises physical Pokémon cards with the camera and keeps a portfolio of them.
Cards, prices, pictures and the portfolio come from the user's own server ([kortopia-server](https://github.com/frankbille/kortopia-server));
the app keeps a copy and works without a connection.

- `Packages/CardScanner`: recognising cards. Camera, recogniser, decision rules, card list and search, and `cardtool`, the command-line
  tool that makes fingerprints and checks the scanner. Knows nothing about portfolios or prices: frames go in, a `Card` comes out.
- `Packages/KortopiaKit`: the server, signing in to it, the sync, and what is kept of it on the phone: the portfolio, the cards and prices (SQLite
  through GRDB) and the pictures. Knows nothing about the scanner.
- `App/Logic`: what the app decides, without needing iOS. The app compiles it, and so does KortopiaKit's package as the target `AppLogic`
  (a relative link to the folder), only to test it on a Mac. It must build for macOS. This is where the scanner and the portfolio meet.
- `App/Sources`: SwiftUI and what needs iOS.
- `App/SignInWindow`: a framework with the system's sign-in window, which the app loads when somebody signs in.
- `project.yml`: source of truth for `Kortopia.xcodeproj`. Run `xcodegen generate` after adding files.

Both packages also build for macOS, so that `swift test` runs without a simulator.

## Principles

1. **Everything is local and fast.** The app opens on the scanner. Screens show what is on the phone at once, without spinners; what is new is
   fetched behind them. Nothing about scanning waits for the network, and nothing that is added may make the start slower: the camera and the
   scanner's cards are begun before anything else is opened (`ScannerStart`), and the sync only when the scanner is ready.
2. **A change to the portfolio is never lost.** It is saved on the phone first, together with its place in the queue, and stays there until the
   server has said that it has it. The server has the portfolio; the phone has a copy, and is the only one with what hasn't been sent. So a new
   version of the app must open data saved by an older one: the database has named migrations that are never edited, and a saved file from
   every version in the tests. Never solve a storage error by deleting data; a file that can't be opened is left untouched and the app says so.
   (Before the release a wipe is accepted when a change needs it, see `AGENTS.md`.)
3. **A wrong card is worse than no card.** When the scanner can't tell, it asks or keeps looking.
4. **The parts are independent**, so that a change runs only its own tests. `scripts/changed_areas.sh` holds the rules, for this Mac and for
   GitHub, and `scripts/changed_areas_test.sh` tests them.
5. **Modern and native.** Use what iOS offers before building your own, and few dependencies.
6. **Danish matters as much as English.** Every string has both in the same change.

## Decisions

Settled with the owner or learned the hard way; don't undo them by accident.

- **A portfolio entry is a copy** of the card's name, number, set and versions (`SavedCard`), not a reference to the card list. New or
  changed card data can never break a portfolio.
- **Card ids never change or disappear**: language + "/" + the source's id, such as `en/sv01-001`. They are the server's: saved portfolios point to them.
- **Every card has a language**, and nothing in the app assumes where the cards come from.
- **One row for each physical copy**, on the phone and on the server, with its own version ("normal", "reverse", "reverse-pokeball"...) and condition. The portfolio's
  grid shows them as one entry per card and version, with a quantity, and the card's page shows them all. See "The copies of a card". The scanner recognises the card, not the version.
- **Card images are copyrighted** and never in the repo, nor in the app. The app fetches a picture from the server when it is shown, and keeps it.
  Without a connection a card whose picture isn't on the phone shows its name and number.
- **What the scanner needs comes from the server**, the cards and their fingerprints, and is kept on the phone: once it has come, scanning works without
  a connection.
- **Prices**: Cardmarket's trend in euro, else its lowest offer, as the server has them. A graded copy has the price for its own company and grade instead, when the phone has one.
  See "Prices for graded cards".
  - **Shown in the currency the user wants**, with the European Central Bank's rates. They are stored, added up and compared in euro. See "The currency prices are shown in".
  - A copy with a condition is worth a share of it. See "What a copy is worth".
  - "–" is a price that hasn't come yet. "No price" is said only when all prices have come and there is none.
- **The condition is Cardmarket's scale**, seven steps, and belongs to the copy, not to the entry. See "The condition of a card".
- **A graded copy** has a company, a grade and maybe the number on its label. The companies and grades are the server's, and the app has no list of its own. See "Graded copies".

## The server and the phone's copy

The API is described in the server's `openapi.yaml`. Everything is under `/api/v1`, and always https.

**Signing in** (`Server/`). The first start asks for the address, then shows the providers that the server lists. The provider's page opens in the
system's sign-in window, so the app never sees a password. The answer comes back on `dk.frankbille.kortopia:/signed-in` with a code that is worth
nothing without the verifier that only this attempt has.

- The window is always a private one: it remembers nobody, so on a shared iPad the next user isn't signed in as the one before.
- `AccountStore` keeps who is signed in. Each sign-in gets a folder and a key of its own, by an id of our own making, so nothing of one user can be
  found or sent as another. `account.json` is written last and removed first: without it, nobody is signed in.
- The key is in the Keychain, on this device only and not in backups, and is renewed when it is a week old. The old one works until the new one has been used.
- **When the session has ended**, scanning and the portfolio go on and changes wait. The portfolio has a mark on its tab and a line at the top. Only the
  same user can sign in again: anybody else is turned away before anything is sent.
- **Signing out** removes the user's portfolio, queue and key. The cards, prices and pictures stay for the next one, and so does the address. The app says
  that the cards are still on the server only when the server has just said so (`SyncModel.loss`).

**The files** are in `Application Support/Kortopia`: `users/<id>/portfolio.sqlite` and beside it the user's picture and `scans/results.json`, and in `servers/<hash of the address>/` the cards and prices
(`catalog-<version>.sqlite`), the scanner's fingerprints and the pictures. The first two are two databases so that saving 25,000 cards never makes a change to the portfolio wait. The
second is only a copy: raise the number in its name (`Catalog.version`) when its tables change, and everything is fetched again. A new
table, as the one for the exchange rates, is a migration instead, and what is there stays. So are new columns: `seriesAndNames` adds the series of a set
and the other names of sets and cards, and starts the two cards feeds over so that the columns are filled, while `complete` stays, so that what is there
goes on being scanned and found offline meanwhile.

**Deleting the pictures** (`CardImageStore.deleteAll`, in the settings) renames their folder and then removes it, so that all are gone at once and a download
meanwhile harms nothing. Only `pictures` and what a deletion that was cut off has left (`pictures-deleted-…`) are ever touched: the prices and cards are
in the same folder, and the portfolio, what waits to be sent and the saved scans are elsewhere. `PictureDeletionTests` compares every other file before and after.
On a Mac, 40,000 pictures take 1 second to count and 6 to delete. Neither makes a download or the scanner wait.

**The sync** (`Sync/SyncEngine`): the portfolio, then the prices for its graded cards and its value for each day, then prices, cards and fingerprints in English, so that scanning can begin, and then
the same for the other languages, page by page. Each page is saved together with the cursor that says how far
it came, so it can be cut off anywhere and goes on from there. **Another kind of data** is one more
`Feed` with its table. The exchange rates aren't one: they are a single small
answer, asked for with its ETag, and take the place of the ones before. They are fetched beside all the rest, so a server that is slow with them, or fails, holds back neither changes nor prices.

- `SyncModel` decides when: when the app opens or comes to the front (everything), a second after a change (the portfolio), when the connection
  is back, on pull to refresh, and again after 3, 15 and then every 60 seconds while it fails. Changes that wait are sent when the app is left.
  It runs with low priority.
- **A change is about copies, never a number**: "one less" of what was on the screen is right whatever another device did meanwhile. A change that is sent
  twice does nothing the second time.
- **When the same thing was changed in two places**, the server's word counts, and then what was done here since is done again on top of it. The
  server does the same when it gets there, so both end with the same. What was removed anywhere is gone.
- **An "add" has a new change id each time it is sent.** The answer to it says if another device has removed the copy, and the server says so only for
  a change it hasn't seen.
- **A `restore` undoes a removal**, for the trade that is undone. While it waits, an answer that says the copy is removed doesn't take it away here. It is never sent in the same request as the removal: the server sends a copy that ends as it began to
  nobody, and what another device did to it may have been passed over while it was gone here.
- **When the server says "start over"** (410, after it was put back to an earlier time) everything is fetched once more on top of what is there. Nothing
  is sent until all has come. Copies that the server lacks are sent again. For the ones it has, its word counts: a version changed, or a copy removed,
  after the backup was made is as it was before. After a restore the server's cursors have to be expired, as its own documentation says: the app can't
  see it by itself.
- A new user on the server with the same name is another user. When a server has been set up from nothing, the phone has the only copy, and the app says so.

**How long it takes** (on a Mac, the app's own code, a server with 25,000 invented cards, 40,000 prices and 2,000 copies): the first sync is 52
requests and 1 MB, 0.7 seconds on the same Mac and 5 seconds when every answer takes 60 ms longer. Without anything new it is 6 requests and less than 1 KB, and a day's
new prices are about 130 KB. While the first one runs, the main thread never waited more than 0.3 ms for it, adding a card took 12 ms at most (6 without), and
the scanner was not slower.

### The user's own picture

The user's profile picture is on our side of a trade and in the settings, and the first letter of the username where there is none (`UserPicture`, `UserPictureStore`). The rules for when to load it are the server's, in
["The user's own picture"](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#the-users-own-picture).

- **The app loads it straight from the provider**, whose address the server gives in `/me`. That is another server, which must never see the session's key: the request is made from the address alone, by a `URLSession` of its own, and
  redirects are only followed to https. A test looks at every header that is sent, also after a redirect.
- **Anybody who has the address can load the picture.** So it is never logged or put in an error, and is only saved beside the copy, in a folder that isn't in backups.
- **The copy is a small square** (192 pixels), saved with the address and the time in one file in the user's own folder, so it goes when they sign out. The session has no cache, so there is nothing else to clean. `ETag` and `Last-Modified` are saved and sent back by us.
- **It is there at once**, read when it is first shown, so no letter is seen before it, and the start doesn't wait for it.
- `/me` is asked when the app is opened, after the scanner is ready, and when the settings are opened. The picture is loaded again when it is a day old, or 15 minutes in the settings: at Pocket ID the address stays the same when the picture changes.
- Without an answer the copy stays. When the provider says that there is no picture, or gives something that isn't one, is more than 10 MB or more than 64 million pixels, the letter comes back, and it is tried again after a day.
- Pocket ID gives everybody an address, and draws initials for those without a picture. The app can't tell the difference.

### The cards for the scanner

Everybody gets the fingerprints of all cards in all languages: there is nothing to choose. In December 2026 that is 42,600 of them, about 133 MB to fetch, of which
65 MB are the English ones, and about 138 MB on the phone. After that only what is new.

- **`FingerprintStore`** keeps them as one file for each language, 3,072 bytes for each, and a small database that says whose each row is. The scanner maps the
  files, so a row that is saved is **never written over or moved**: new ones go last, and when too many are nobody's, another file is made and takes over. The rows are on the disk before
  the database counts on them. So a download that is cut off, a phone that is full or an app that is closed leaves what was there.
- **A language is scanned when all of it is here** (`KnownCards`), cards and fingerprints: with half a language a card could be taken for the one that looks like it. English comes first,
  so that is what the scanner starts with. Until then the panel says how far it is, or why nothing comes. The other languages join while the scanner runs.
- What is there goes on being used while something newer comes, also when the server says "start over".
- They stay when the user signs out, like the pictures, so the next one can scan at once.
- `CardRecognizer.method` is how the fingerprints are made, and the app asks for that kind only. A server without it answers 404: the app says so and goes on with what it has.
- iOS gives the app about half a minute after it is left. Then the download stops, and goes on when the app is open again.

## The copies of a card

The card's page (`CardDetailView`, `CopiesSection`, `CardCopies`) belongs to the card, not to a version of it: every tile of the card opens the same page, with the tapped version's lines first.

- **A line (`CopyLine`) is only a way to show copies that are the same in everything.** What is done is done to certain copies, by their ids: to all of the line, as it was shown, or to one of them, which is the newest. Anything that is
  added to a copy belongs in what makes copies alike, and is shown where the condition is, as a grading is.
- **A copy that isn't as it was shown is left alone.** The database looks at each of them once more in the transaction (`change(_:_:)` with `ShownCopy`, as when a trade is finished). If one is gone, or has another version or condition,
  nothing at all is changed, no other copy is taken instead, and the page says so in one line for a few seconds. So it doesn't matter what a sync did while a menu or a question was open.
- **Changing all of a line is all or nothing**, with its place in the queue, and goes to the server in one request: what has the same time in the queue isn't split over two (`nextRequest`), unless it fills more than one by itself.
- **"+" adds one like the line**, condition included, since the user says so on a line that says what it is. A copy added by scanning, or by "Add another version", has no condition.
- **"−" takes the newest**, and asks before the last one of a line. After another device has changed the lines, or they have moved, taps on the count and choices in a menu do nothing for half a second: another line may have come under the finger, and
  iOS draws an open menu anew, so that it is always about the copies it shows.
- **A line is the same one as long as its oldest copy is in it**, so it stays in its place while the count or all of it changes.
- **Without any copy left**, as when another device has removed them or the portfolio was moved to another user, the page keeps its card and says that it isn't in the portfolio. It only closes when the user removed the last one there.
- The versions to choose from are the card list's, those saved with our copies, and those our copies have. So one that has gone from the list is still shown, kept and possible to choose.
- A version without a price says so, and is counted beside the total. Amounts are added up in euro and converted once, so in another currency the lines can differ from the total by the last decimal, as everywhere in the app.
- The menu of a line is for all of the line, with "Only one of them" as a menu of its own, and the heading "All 5 cards" is a menu for all lines, so that nothing takes more taps than when the page had one version. The number of taps was counted: one more copy is 1, another version or condition 2.
- A tile of the set screen says how many we have of each version (`CopyText`), and opens the page at once.

## The master set

The set screen can count every version of every card instead of one of each (`MasterSet`, `SetModel.Count`). It is one choice for the app, in the menu with the sorting: somebody who goes for master sets does so in most of them, and until it is
chosen nothing looks different. The value of the set is the same with both.

**What counts**, from what collectors' guides agree on ([Cardlines](https://cardlines.com/pokemon-master-set-guide/), [Cardrake](https://www.cardrake.com/guides/master-set), [PokéCottage](https://pokecottage.com/151-master-set-guide),
[TCG Watchtower](https://tcgwatchtower.com/pokemon/sets/classic/jungle/master-set), looked up on 2 January 2027):

- **One place for each card**, also above the printed number, **one for its reverse, and one for each pattern** (Poké Ball, energy and so on). Copies, conditions and grades don't matter.
- **First edition, shadowless and unlimited fill the same place.** TCG Watchtower counts Jungle as 64 cards in one edition, and Cardrake has the printings in a "grand master set". So somebody who collects first editions gets a right count too.
- **Stamped cards, cosmos holos from products, errors and tournament decks don't count**, but are shown. The guides put them in the grand master set. Collectors on [Elite Fourum](https://www.elitefourum.com/t/master-sets-simple-question/24923) disagree
  about them. Everything in the card list would be wrong: Prismatic Evolutions has 472 versions there, and the guides say 447.
- **Normal and holo are one place**, and either fills it: the other one is usually from a theme deck. At most 8 in 100 cards of an ordinary set are listed plainly as both.
- **A kind of reverse that fewer than 5 cards of the set have doesn't count.** It comes from a product, or is a mistake in the list. What decided it: Jungle is listed with 2 reverse cards, from long before there were any, the Trainer Gallery of Brilliant
  Stars with 2, and Sword & Shield with 2 cards with a Quick Ball and 1 with a Great Ball. The smallest kinds that are real are the reverse in Mega Evolution Energy, on 8 cards, and the Team Rocket pattern in Ascended Heroes, on 10.
- A card that is only listed as something special, such as gold or a stamped promo, has that as its one place. One that the list has no versions of (two promos) is there with any copy.
- **A copy in a version that isn't in the list, or a card that isn't, is shown and never counted.** Such a card is never ticked, and it says "Not counted" with the version.

**Where it can't be counted** the screen counts different cards as before and says so in one line, as a wrong count is worse than none. `MasterSet.init` decides it from the list each time, so a set comes back by itself when the list is corrected. With the list
of 1 January 2027 that is 57 of the 202 English sets:

- **Other languages than English.** Of traditional Chinese, 44 of 83 sets lack the versions. Japanese sets such as Tag All Stars have no reverse cards in the list, and Terastal Festival differs by a few from what a Japanese site says.
- **No card is holo** (45 sets): then the list has called everything normal. That is nearly all of XY and Sun & Moon, where 120 to 140 reverse cards are missing in each. A few small sets are left out too although their cards may be right: Southern Islands,
  Best of Game, Poké Card Creator Pack, Pokémon Rumble, Kalos Starter Set, Scarlet & Violet Energy and the XY trainer kits.
- **More than one card in six is listed both as normal and as holo** (11 sets): then both came in the packs, and one place would be too few. That is McDonald's 2021, which collectors count as 50 and the rule as 25, the POP Series, and the Nintendo
  promos. The highest among the others is Black & White with one in eight.
- **Fewer cards than the printed number**: the trainer kit with Lycanroc has 18 of 30. My First Battle also lacks some.
- **A kind of reverse that we don't know, on 20 cards or more**, is a new pattern: add it to `MasterSet.patterns`. No set has one now.

**How good the count is**: the same total as the guides in Jungle, Neo Genesis, Team Rocket Returns, HeartGold SoulSilver, Evolutions, Evolving Skies, 151, Surging Sparks, Prismatic Evolutions, Destined Rivals and Mega Evolution. It differs in Expedition (330, the
guide says 325), Diamond & Pearl (249, 251), Black & White (227, 219), Ancient Origins (172, 174), Burning Shadows (285, 299) and Sword & Shield (381, 399, which has the basic energies). Some of those pages contradict themselves, so the rule wasn't
changed to fit them. Only totals were compared, not each card.

A card that isn't complete says "2 of 4" on its picture and what is missing under it: two versions by name, or how many. Its page and its preview have all the names.

## The condition of a card

`CardCondition` (`App/Logic`) has the steps, best first. The code is what is saved in the copy's `condition`, on the phone and on the server:

| Code | Name | Short |
|---|---|---|
| `mint` | Mint | MT |
| `near-mint` | Near Mint | NM |
| `excellent` | Excellent | EX |
| `good` | Good | GD |
| `light-played` | Light Played | LP |
| `played` | Played | PL |
| `poor` | Poor | PO |

- **The codes never change**: they are in the server's database and read by later versions. Empty means not set, and the app never sets one by itself.
- **A code the app doesn't know is kept** and shown by its words ("psa-10" as "Psa 10"), and only another choice by the user replaces it. So a later version can
  add codes while an older one is still in use. The server takes 40 characters.
- **One entry has all copies of a version, whatever their condition**, so everything that counts copies is untouched by it. It is chosen on the copy's line on the card's page.
- A scanned copy begins as not set.
- A change of condition says nothing about the version, and the other way round, so when two devices change one each, both are kept.
- The help is the last line of the menu with the steps, where somebody who can't choose is already looking.

### What a copy is worth

A copy with a condition is worth a share of the usual price. The rule is the server's, in
["What a copy is worth"](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md), and so are the shares. Where they come from, and how far off they can be, is in
["The price for a condition"](https://github.com/frankbille/kortopia-server/blob/main/docs/DECISIONS.md#the-price-for-a-condition).

- **What a copy is worth is decided in one place**, `Portfolio.price(of:)` (`App/Logic/CopyPrice.swift`): how much, which price it follows from, whether that is for its grade, from which day and from whom. The portfolio, the sets,
  the card's page, both sides of a trade, every total and the last point of the graph ask it. Put a new rule there, and nowhere else.
- **The share is worked out in one place**, `ConditionShares` in KortopiaKit, and does exactly what the server does for the value of each day: whole cents, each copy rounded up by itself, then added up. If they differ by a cent, it is a mistake.
- **The app has no shares of its own.** They come with every answer to `/portfolio/sync` and are saved together with the copies and the cursor. Other shares alone count as a change of the portfolio, so all values follow at once. Without
  any, before the first sync or with an older server, every copy has the price as it is. The ones in `SampleData` are only for previews.
- The price that was fetched is never changed, and only copies we have follow their condition: a scan, a choice, a preview and a card missing from a set show the price as it is.
- **A calculated price has "≈" before it**, and VoiceOver says "about". On the card's page the line says what it was calculated from ("90% of €325.01"), and the explanation is behind a
  question mark above the lines. Never call the price from Cardmarket "the near mint price": it isn't for one condition.
- **Calculated means that a copy is worth something else than the price as it is.** So nothing is marked for near mint while its share is 100%, for a card of one cent, or when there is only a lowest offer.
- The totals of the portfolio and of a set have no "≈", although calculated prices are in them.

**What was found**, on 29 December 2026:

- [Cardmarket](https://help.cardmarket.com/en/CardCondition) has these seven. In the USA, TCGplayer has five: Near Mint, Lightly Played, Moderately Played, Heavily
  Played and Damaged. CardTrader and eBay have their own.
- Nobody has an official translation between them, and those who made one
  ([1](https://tcgshopkeeper.com/cardmarket-card-conditions/), [2](https://help.cardnexus.com/articles/6146447), [3](https://rarecards.nl/en/pages/kaartconditie)) agree
  only on the best steps: Near Mint is the same, Excellent about Lightly Played, and Good about Moderately Played. **"LP" is not the same in the two**: Cardmarket's Light
  Played is two steps below Excellent.
- Danish shops use Cardmarket's scale with its English names, and the word "stand": [Luckbox](https://www.luckboxcardshop.dk/pages/condition-guide),
  [AndCards](https://www.andcards.dk/vare/espeon-ex-155-prismatic-evolutions-nm/), [Pokémonportalen](https://pokemonportalen.dk/pages/guide-til-kortstand),
  [Pocketmonster](https://pocketmonster.dk/blog/saadan-vurderer-du-dit-pokemon-kort/). So the names aren't translated.
- **There are no free prices for each step.** TCGdex and Cardmarket's own price file have a lowest offer, a trend and averages, none of them by condition. Which
  conditions they cover isn't said anywhere we could read, except that Cardmarket's [old API](https://apiv2.cardmarket.com/ws/documentation/API_2.0:PriceGuide) had a lowest
  price for Excellent or better beside the ordinary one.
- Cardmarket's help page was read, but not its table with the description of each step. The help in the app is in our own words, after the sites above that explain it.

## Graded copies

A company has judged the card, given it a grade and sealed it in a case, a slab. What the server does with it is in its documentation, in
["Graded copies"](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#graded-copies). `Grading` is saved on the copy, on the phone in columns of its own.

- **A grading is one thing.** A change says all of it again, so the number never ends up beside another grade. Its place in the queue is a change with nothing else in it.
- **An "add" never has a grading.** It follows as a change of its own at the same time, so a grading that the server refuses can't take the card with it.
- **Only a server that takes gradings gets one**: its last answer had `gradingCompanies`. An older one refuses the whole request, so until then those changes stay in the queue and the others are sent. If the
  server becomes an older one between two answers, the refused request is sent again without them, and its answer says so.
- **The first time the app sees the field** it sends what waits, and then fetches the portfolio once more on top of what is there, as after "start over": before it was updated it may have gone past gradings without seeing
  them. How far that has come (`CatchUp`) is saved with the cursor, so it goes on after being cut off. A phone that is new doesn't need it.
- **When the field goes missing**, the list and the gradings stay. When it is back, a grading that the server has lost is sent again. So one that another device took away just then can come back, which is better than losing it.
- **A code that isn't in the list** is shown as it is ("moss 11"), counts as graded and is kept. It can only be exchanged for one that is in the list.
- **The condition is kept** but doesn't count and isn't shown, and is back when the grading is taken away. "All 5 cards" sets the condition of those that aren't graded.
- **It is worth the price for its company and grade**, and without one the ordinary price as it is. It never gets a share for its condition. Where it is the ordinary price, the app says that it is that of a card that isn't graded. Only totals don't.
- **It is for one copy.** On a line of several alike it is the newest. Slabs with different numbers have lines of their own, and "+" on one adds a copy with its grade and never its number.
- **Few taps**: the company that most of the user's slabs are from is chosen beforehand, and all grades show at once. The grade never is chosen beforehand: "10" of one company isn't "10" of another.
- `GradingList` has the names and the company's own words for the grade. The slab is drawn as below.

### Prices for graded cards

The server has prices for some cards in a certain grade, and gives the phone those of the cards in the portfolio (`/portfolio/graded-prices`, `GradedPriceFeed`). Its documentation has
[how they work](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#prices-for-graded-copies) and
[why](https://github.com/frankbille/kortopia-server/blob/main/docs/DECISIONS.md#prices-for-graded-cards).

- **Only for that very card, version, company and grade.** Never one from another grade or company, and nothing is worked out from the others: then it is the ordinary price, and the app says so.
- **They are the user's**, kept in the portfolio's database (`gradedPrice`) because they say which cards are in it. So they go when the user signs out, and the next user never sees them.
- **All grades of a card come**, so a copy that is graded, or gets another grade, follows at once and without a connection. They are asked for after every change too, for a card that was just added.
- **A price of a card that has left the portfolio stays** on the phone. When the card comes back, all its prices do too, also the ones that are gone, which then have no amount.
- **They come in dollars.** The server converts nothing. The app makes them euro with the newest rate, not rounded, so that with dollars chosen one is shown exactly as it came. Without a rate for the currency the copy has the ordinary price, with the note: no rate is made up.
- **They are renewed every few days.** So the card's page says from which day one is, and the help behind the question mark says that some days old is normal. It is never marked as a fault.
- **In a trade** the card means a copy of ours, which has its price for the grade along. What the other person gives can't be graded there, so it has the ordinary price.
- **An older server** answers 404. Then there are none, and graded copies have the ordinary price as before. It is asked again with everything else, not after each change.
- **Two sources for the same grade**: the first by name counts, as at the server.

**Who they are from has to be said** (`PriceCredit`, `PriceCredits`). [PokeInvest's terms](https://www.pokeinvest.io/terms) ask for "Prices by PokeInvest" with a link to its page, on the screen where its prices are.

- It follows from the source that the server names with the price. **The app knows `pokeinvest`**, so `kortopia-sync` has to deliver under exactly that name. A price from a source that the app doesn't know is shown without any credit: add the source in
  `PriceCredit` before the server gets prices from it.
- It is there only when such a price counts in something on the screen: under the value of the portfolio (also when only days in its graph count with one) and of a set, under the copies on the card's page, in a trade, and on the card opened from one.
- The words are theirs, so they aren't translated. VoiceOver reads them as English. No logo.

**The slab on the card's page** (`SlabLabel`, `SlabDesign`, `SlabView`, `CopyChoice`, `ChipText`). The large picture shows one copy: the slab when its line is graded,
the card's picture as before otherwise. Opening the page shows the first line of the version that was tapped, else the first graded line, else the
first; when there are several lines and one is graded, a chip per line under the picture chooses another, and the row scrolls to the shown chip.
The choice keeps all of the line's copies, oldest first, so that it follows the line when lines merge or are removed and when another device takes
its oldest copy away. Any saved change keeps the line that was shown before it as the choice, so that a change to another line moves nothing; only a
change to one copy of that very line keeps that copy instead, so that the picture follows it into another line (`CopyChoice` and `CardCopies`, with
tests). Lists, the grid, scanning and trade keep the plain picture.

- `SlabLabel` (App/Logic) decides what the label says, from the card, the set's release date, the grading and the list; the view only draws it. A company
  or grade the list doesn't know gets the neutral design, shown by its code. The number is left out of everything printed, as with `Grading`.
- `SlabDesign` holds one small description per company, found by the company's code: colors, which text sits in which column or row, the code's
  kind, where the logo goes. `SlabView` draws them all with the same code. The designs imitate the companies' current labels, and BGS's panel
  color follows its grade. The links they were made from are in the pull request that added them.
- The code on the label is drawn with the system's generator (CoreImage), only when there is a number: a QR of the company's page
  (`GradingList.page`), or a barcode of the number, rendered at the pixels it is shown at so that no module is resampled away. No number: its
  place is left out. Never invented. Which of them a camera can read is measured in the pull request; one that cannot be read is decoration.
- The logos are copied into the app by a build phase (`scripts/copy_grading_logos.sh`, rendering through `scripts/render_logo.swift`) when
  `grading-logos` is in the shared folder; without them the company's name is written as text in the same place. The phase declares its output,
  so that a build that only added or removed logos signs the app again. `KORTOPIA_NO_LOGOS` builds
  without them and `-no-logos` starts without them, which is what `scripts/smoke.sh` passes.
- VoiceOver says the company and the grade once, and doesn't read the label piece by piece. A chip says the version when the lines span
  several, then the grade or the condition and a slab's number or its place (`ChipText`, with tests); the shown chip is marked selected, and
  an ungraded chip shows the same words as a caption on the picture.

**The number on the label** says which slab somebody owns. It is never logged and never in an error: `Grading` leaves it out when it is printed. It is only sent to the user's own server, and to the company when the user opens its page.
That it is found there doesn't prove anything, as labels are copied. So the app never says "verified", "genuine" or anything like it, with a sign either.

**The code on the label** (`LabelCode`, `LabelReader`). No company says what is in it, and it hasn't been tried on many slabs yet.

- Only a number, and maybe the company, is taken from it. An address in it is never opened or shown: the page is always the one from the server's list (`GradingList.page`).
- A bare number never chooses the company, as most fit several. An address does, by its host, which has to be exactly that of the company's page.
  `my.taggrading.com` is written in the code, because the server's documentation names it and the list doesn't have it.
- EAN and UPC are a shop's. A bar code can be misread, so it has to be read the same way three times.
- The camera is one of its own (`LabelCamera`), and is only made when the user asks for it. The scanner's is stopped first, and comes back with the Scan tab.

**In a trade**, our card means a certain copy, so a slab has its grade, number and price along.

- The guess is a copy that isn't graded, as long as there is one. The user chooses a slab where the condition is chosen.
- A slab never goes out in place of a card that isn't one, nor the other way round, nor one slab in place of another. If it is gone, the overview says so and it stays as it is.
- The undo puts it back with its grading. On their side nothing can be graded: that is done on the card's page after the trade.

## The value over time

At the top of the portfolio (`ValueView`): the value now, what prices and what cards have changed since the period began, and a graph. The server works out each day,
and [its documentation](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#the-value-of-each-day) says what is in one. The phone keeps them in the portfolio's own
database (`portfolioDay`), so they belong to the user and go when they sign out. All sources and currencies are kept, and Cardmarket's in euro are shown, together with what graded copies were worth.

**The last point is the value now**, the app's own (`Portfolio.totals`), and never the server's value for today. `ValueGraph` puts the two together:

- **What isn't known to come from prices comes from cards**: added, removed, in another condition, or with a first price. The server counts in the same way.
- **The server has today**: its value is replaced by the value now, and its `fromPrices` is what prices did today. So a card added a moment ago without a connection is in "Cards" at once.
- **It doesn't have today**, as just after midnight or before the day's prices: today is one more point, and nothing of its step is from prices, since the phone has the prices of the last day.
- **The days have come, but not the prices**: the days that are newer than the phone's prices are left out, or the graph would go up and down again.
- **The prices have come, but not the days**: the copies added after the last day are cards, and the rest is prices. A copy that was removed meanwhile counts as prices until the days come. It
  is seldom so and doesn't last: the days are asked for before the prices, and again after 3, 15 and 60 seconds when they are behind (`SyncModel.behind`).
- **What the phone can't tell**: when prices for the same day are delivered twice and only the prices or only the days have come, the difference is in "Cards" until the other has. The line is right all the while.
- **What graded copies with a price for their grade were worth** comes as parts of the day (`PortfolioDay.graded`), in the currency of those prices, and is asked for with `graded=true`. The app makes them euro and adds them up
  (`PortfolioDay.inEuro`). The day a copy got its first such price, the difference is "Cards", at the server and here. It is only asked for when the phone has exchange rates, as the value now can't count with those prices without them either.
- **After the update to an app that asks for them**, the server gives all days once more. They are saved beside the ones from before (`round` in `portfolioDay`), and take their place all at once. The prices for the grades are told to the screen at the same
  moment as the days, so the value and the graph change together. Is it cut off in between, the old days stay, and the difference is in "Cards" until the new ones are there.
- **No days until all have come once**, and no graph until all prices have: half of either shows changes that never were.
- **A day is the server's**, from midnight to midnight in Central Europe, wherever the phone is (`Day`). If the phone's clock is behind, today is the newest day there is.
- **A missing day is never zero.** The line goes on to the next one, and a period that begins on such a day begins with the last value before it.

**Prices and cards are never added together.** There is an amount for each, with a mark in the colour it has in the graph. The line is the value. The grey under it is what the value would be if no price
had moved since the period began, so a card that is bought lifts both, and only the green between them, or the red, is what prices did. With a finger on the graph, both amounts are until that day.

**The percent is only of prices**: what they did, as a part of the value when the period began and everything that came in since. So 50 kroner more on cards for 100 is 50%, and with another card for
1,000 it is 4.5%. It always has the same sign as the amount, is never below −100%, and works from zero. Without any value at all there is none. Turned down: a part of the first value alone
(many new cards make it enormous, and from zero there is none), and the usual one for funds, day by day (it can say plus when the amount is minus).

**The periods** are the ones shorter than the history, and all of it. The choice is saved as it was made, also while there are too few days for it.

**One rate for what is shown, and the day's own for what graded copies were worth.** The graph is in euro and shown with the newest rate, as the value now. With another rate for each day, every price would seem to go up and down with the currency, and the two
amounts wouldn't add up to the change. But a price in dollars is worth more or less in euro when the dollar moves, and the value of a day is what it was then. So those parts are made euro with the rate of their own day, from the server's `/rates/history`, which is only asked for
when there are such prices (`rateDay` in `Catalog`, `RateHistory`).

- **What a rate does counts as prices**: no card came or went.
- **A day without a rate has the last one before it**, as the bank has none for weekends. A day before all of them is left out, as if it was missing.

**Quick with years of days**: 1,500 of them are about 50 KB the first time, and then one request of less than 100 bytes. They are read in the background after the
start, and at most 240 points are drawn (`ValueGraph.drawn`), always with the highest and lowest. A finger finds every day all the same.

## The currency prices are shown in

The user chooses it in the settings. Until then, and with "Automatic", it is the one of the phone's region, whatever the language. `CurrencyModel` (`App/Logic`) knows the choice and the rates, and
makes the `PriceText` that everything shows prices with.

- **Only the text is converted.** Prices are stored, added up, sorted and compared in euro. The one exception comes in another currency: see "Prices for graded cards". A sum is added up first and converted then, and rounded once, when it becomes text. So a new rate or another currency
  never changes an order, a percent or the shape of the graph.
- **One place turns an amount into text**: `PriceText`, which a view gets from its surroundings (`@Environment(\.priceText)`). It can't be made without a currency, so the compiler finds a place that was forgotten, and
  a change is seen at once on every screen. Anything new that shows money, such as trade mode, adds up in euro and calls `euro` (an amount) or `change` (with a sign).
- **Euro is what is left when there is no rate**, because the ordinary prices come in it, so nothing is made up. That is so before the first rates have come, for a region whose currency the bank has no rate for, such as Vietnam, and when
  a currency goes away, as when a country gets the euro. What the user chose is kept, and counts again when there is a rate.
- **The rates** come from the server's `/rates`, each time everything is synced, and are kept with the prices (`Catalog`), so they are there without a connection and for the next user. The last ones are used however old they are:
  the list of currencies says which day they are from. When the server has none (404), the phone keeps those it has. Nothing waits for them, and the amounts change where they are when they come.
- **New rates wait for the card on the scanner** (`CurrencyModel.hold`), and are used from the next one, or as soon as the user goes to the portfolio. A longer amount moves the buttons with the versions, and somebody may be about
  to tap one. All screens have the same currency meanwhile. What the user chooses never waits.
- **The bank has to be named** as the source where rates are shown or in the settings. Both do it.
- **All currencies that have a rate can be chosen**, about 30: kroner, euro and dollars first, which are always there, and the rest by name.
- Amounts are written as the phone's language and region do it ("74,60 kr." with Denmark as the region, "DKK 74.60" on an American phone). Not with the shortest sign: "kr" is also Swedish and Norwegian.

## Trade mode

Two people with their cards between them compare what each side is worth (`Trade`, `App/Sources/Trade`). It is a mode of the scan screen: the same camera and
recogniser, but a scanned card goes into the comparison instead of becoming a result. The app always opens on the normal scanner, also in the middle of a trade.

- **One item is one physical card** (`TradeCard`), as in the portfolio. Only finishing the trade changes the portfolio, and undoing that. See below.
- **The side is guessed once**, when the card is scanned: ours if we own more copies of it, in any version, than there are on our side already. A guess never moves a card that is there.
- **Our card means a certain copy**, so that it is worth the same as in the portfolio: of the copies that no other card means, the version we have most of, then the condition we have most of, and else the newest. It has
  the version and condition that its copy has now, and keeps them if the copy goes. A version or condition that the user chooses finds another copy, or none. When a card is moved, what was chosen stays, and what was guessed is guessed anew.
- **The same card or another copy**: the recogniser reports a card again when it has been gone for 5 frames, about 0.4 seconds, which a hand or a reflection can do to a card that is held still. In trade mode it counts
  only after 0.8 seconds without a card (`Trade.away`), or when another card was scanned in between. So two copies need a moment between them, and never lie on top of each other.
  Only time when the scanner looks counts: not the search, another screen or the app in the background (`Trade.scansAgain`).
- **A question is answered by the app itself** when it came with no number read and no card reported before it: in a trade it is answered with the card that is held, wherever it is among the choices, so the app does not
  ask in the middle of a trade about the card that was just added. A card chosen by hand is answered too, and another version held up right after is still asked about, not answered away.
- **Both sides have the same prices and rate.** Sums are in euro and are converted once. The difference is between the two sums as they are shown (`PriceText.difference`), so that the numbers on the screen add up.
  A card that is read in the middle of a sync, and has prices of a newer day, takes the others along (`PriceBook.load(_:with:)`).
- **Nothing moves under a finger.** Amounts have fixed places, new prices and rates change only the text, and for half a second after the cards have changed places, taps on them do nothing (`ScanModel.pause`).
- **Whose side is whose is said, not only coloured**: each side has its name, also while it is empty, ours has the user's picture or first letter (`UserBadge`) and theirs a person (`SideBadge`), and the latest card has the same mark.
- **A removal can be undone for 5 seconds** (`Trade.undoTime`), and never past the next scan or closing the mode. It stays longer while VoiceOver or Switch Control is on (`Trade.undoStays`). When it goes, taps pause as above:
  the latest card's buttons take its place.
- **Done and the trash button** are there only with cards in the trade, and keep their places without them. The trash button cancels the trade, after asking: the cards go, the mode closes, and there is no undo. Closing the mode keeps the cards.
- **Never say whether a trade is fair**, not with a colour either. Without words, the seesaw shows which side is worth more, and the weight on it by how much. Our side is always left and in the app's colour, theirs right and violet.
- **Kept on this phone only**, in the table `tradeCard` of the user's own database: it goes when they sign out, nothing of it is sent, and a trade that is done changes it and the portfolio in one transaction. If it
  can't be saved, the comparison goes on in memory.
- **Where things are** is `TradeLayout`, from the size of the window and not the kind of device: our side, the camera and theirs beside each other from 960 points, the camera above the sides from 640, and else as on an iPhone, with the
  same panel and guide as the normal scanner and one list at a time in front of the camera (`Trade.list`). Nothing is scanned behind that list, although it is within the scan screen: `Scanner.reading` says so.
- The camera picture is a view of its own size there, and the same view in both modes, so that turning the mode on doesn't restart it. In the narrower picture on an iPad the card fills more of the frame than in the normal scanner.

### When the trade is done

"Done" opens an overview of what goes out of the portfolio and what comes in (`TradePlan`, `TradeReview`). Nothing is changed until the user confirms.

- **What is done is what was shown.** Confirming hands over the plan that is on the screen. It is made anew right before, and the database looks at every copy once more in the transaction: one that is gone, or has another version or condition,
  stops all of it. A sync that changes the plan while it is looked at shows the new one, says so, and taps do nothing for half a second.
- **Which copy goes out**: the one the card means, else one like it, else one of the same version in another condition, first one without any. The overview says which condition the portfolio has. All cards get their first choice before any gets a second
  one, and no copy is taken twice. **Never another version**: such a card, and one we don't have, is first in the overview, stays as it is, and the rest is done.
- **All or nothing**: the portfolio, the queue and the emptied comparison are one transaction (`finishTrade`, `undoTrade`).
- **The undo** lasts until the next card is scanned in trade mode or the app is closed, much longer than for a removed card: it puts the portfolio back. So it can never meet a new trade, and the database refuses it if it does. It is offered in the sheet that says what was done, where nothing is scanned: with cards
  on the table the next one could otherwise be scanned at once and end it. After that it is on the panel.
- **A copy that comes back is the same one**: whole rows are put back, with their id, condition, date and place in the order, also with columns that are added to the table later. The server gets a `restore`.
- An undo also brings back a copy that another device removed in the meantime: the user asked for it back.
- Until the portfolio has come for the first time, a trade with a card that isn't there can't be finished: the card would come afterwards and stay.

## Recognising a card

The approach was settled in a prototype and works; build on it rather than researching it again. It uses only Apple's Vision framework.

1. **Crop**: the guide on the screen, and also the card's own outline when one is found that overlaps the guide by more than 60%.
2. **Fingerprint** the artwork and the whole card (`VNGenerateImageFeaturePrintRequest`, revision 2) and compare with every card, brute force, each language by itself.
3. **Read the number**: bottom left on cards since 2017, bottom right before. The corner where the best artwork match has it is read
   first, and the other one only when that didn't confirm a card. The forms are "12/198", "60a/122", "TG1/TG30", "SL1" (also SH, AR, RT),
   promo codes such as "SVP 45" and "SWSH 1", "12/SV-P" on Asian ones, the promo numbers "001/30th-P" and "001/SM-P", and the Gem Pack
   numbers with four digits before the line, as "2607/07" (both "2607/7" and the bare "2607" are kept, because packs 1 to 3 file their
   cards under the bare number).
4. **Look for the stamp** (`StampDetector`), only when the cards it could be are both with and without the anniversary stamp: a flat
   yellow mouse head with black-tipped ears and a red digit on each cheek. It looks at the colours of the straightened card and
   takes about 2 ms.
5. **Read what the text is written with** (`CardScript`), only when something depends on it. See "Which language" below.
6. **Decide** over several frames (`ScanTracker`, where the thresholds are):

| Outcome | Rule |
|---|---|
| Accept by number | The number belongs to one of the 25 best artwork matches, within 0.20 of the best in any language. One frame is enough. A number with four digits before the line (Gem Packs) is also looked up in the index and compared with the frame, whatever rank the picture search gave the card, as long as the looked-up card is within 0.20 of the best match. A twin or rival (below) can hold the number back. |
| Accept by artwork | Similarity of at least 0.70, at least 0.05 ahead of the next card, 4 frames in a row, no conflicting number, and no other card with the same artwork. |
| Accept by number only | The card has no reference image: the same code read 3 times, a code no other card has, no close rival, no clear artwork match. |
| Accept by stamp | The stamp is seen in 2 frames and only one of the cards it could be has one. With two, the question is only between them. |
| Ask | Lookalikes, or cards with the same artwork, stay undecided for 12 frames, or two cards share both artwork and number (and no stamp is seen). Also when the text can't say which language it is, when a twin or rival below holds the number back, and when a number was read twice that confirms nothing (below). |
| Another language | The text is written with something that none of the cards it looks like is, in 2 frames. The panel says which language, and that the card isn't here. |
| Known picture | The card isn't here, but surely its picture in another language. The panel says so and shows those cards, which can be opened but not added. See "A card that isn't here" below. |
| Gone | Similarity below 0.60 for 5 frames. The same card can then be scanned again. |

**Twins and rivals.** The two kinds of Chinese share pictures and numbers in some sets (SI with CS4DaC, SH with CS2DaC). When the text
can't say which kind it is, a number is only enough when no card in the other kind has the same printed number and a picture within 0.10
of the read card's own likeness; otherwise the twin is among the choices. Cards with the same picture whose numbers differ in one
character (rivals, as 7/165 and 8/165) are asked about at the second reading of the number or at frame 12, with the read card first; the
number decides between them only when the read card is also 0.02 ahead of every rival in the picture and no rival's number was read in
any frame. When the read number has four digits before the line, any card with the same picture counts as a rival, and the best match too
whenever its number differs, so that a number misread in two digits neither accepts another pack's card at once nor leaves the best match
out of the question; otherwise only versions of one card, in the same set, language and name. In English the rivals rule doesn't apply, as
names in Latin letters give no word to compare. **One question per card in view.** Every question, and the accept by number when no rival
holds the number back, go through one test, in every language, English and Japanese too: a card that was accepted, chosen or asked about
stays quiet until another card is really in view, meaning the number read names the best match and that card was not reported, or no
reported card is among the picture ties. A number read clearly says another card is in view too, when the picture cannot show the change,
because a reprint has the same picture: the number read in 2 frames, no reported card's number read in between, on a card that shares the
best match's picture or is within 0.05 of it, and not one character from a reported card's number, nor read with four digits before the
line (Gem Packs), so that a misread digit never decides between those. A misread digit that names a neighbour is neither, so one misread
frame neither accepts another card nor asks again while the best match is still the reported card, also after the user picked or dismissed
a choice; a misread frame whose number names a best match that was not reported can still replace a picked card, as on main. What was read
is counted meanwhile, so that another version held up right after is accepted, or asked about,
when its number meets the same rule: read in 2 frames, the read card 0.02 ahead of every rival, and the first one's number not read since.
When a number was read twice and confirms no card, the app asks after 12 frames with the card the number names first, looked up in the
index (regular numbers too, in a language that fits the script that was read, and only within 0.20 of the best match), also when the number
was read early and then lost. Unless no card in the data has that number: then there is no question with only wrong cards, and what the app
said before stands, meaning the message about a set that isn't here when the number shows it, and otherwise nothing. A number read with
four digits before the line never shows that message, as its digits after the line say nothing about a set size.

"The same artwork" is decided while scanning (`CardIndex.sharingArtwork`), by comparing the artwork of the card with every other:
similarity of 0.90, 0.80 for cards with the same name, or 0.65 for two cards marked `reprinted`. The mark is set by the download tool on
cards that are printed again (same name, text and illustrator) in a set of reprints, or as a card there is no picture of. Cards with the
same name and number always count, whatever they look like. Two cards known to be drawn by different people need 0.90, as if their
names differed.

### Which language

The same artwork is printed in several languages, often with the same number, so neither says which card it is. **The language is read, never guessed** (`CardLanguage.swift`).

- **Each language is searched by itself**, and within one everything is decided as if there were no others. So English cards aren't asked about more often because the Japanese ones are there.
- **The script** is read from the text in the lower half of the card: kana is Japanese, and traditional and simplified Chinese are told apart by the characters that only one of them has.
  Too few letters, or a mix, says nothing. It takes 100 to 150 ms, five times as long as anything else, so it is read only when several languages are possible, when the card may be in another language than English, or when there
  is only the artwork to go by. After two equal readings it isn't read again for that card.
- **In English** the number or the artwork is enough, as before. **For the others the text has to say it too**, and a number counts only for one of the three best matches: sets of the same size are
  many, and a card may be known in only one of its languages. A number with four digits before the line (Gem Packs) is the exception: it is looked up in the index and counts whatever rank the
  picture search gave the card, as long as the looked-up card is within 0.20 of the best match, and every read number is looked up to be shown among the choices when nothing is confirmed, within 0.20 too.
- When the text can't be read the app asks, also when only one card is left to choose from: the same card may exist in a language that Kortopia doesn't have it in.
- **The best match of all languages counts, also when the text has ruled its language out.** Otherwise a card that isn't here is taken for one in its own language that only shares its number:
  sets of the same size are many, and only few simplified Chinese cards are known. A card found by number is at most 0.20 behind it. Without a number, a language that is 0.10 or more
  behind doesn't have the card, unless it has one with the same artwork.
- **The number isn't in the data for Asian cards.** It is made from the card's number and the size of its set (`AsianNumber`). Three sets have a wrong size at the source and are corrected there.
- A new language is a line in `CardLanguage.all`, what it is written with in `CardScript`, and the checks below.

The 0.20 was measured in December 2026. Right cards were at most 0.03 behind on saved scans, 0.10 on simulated ones and 0.15 on simulated ones with glare and scratches. The wrong ones on
photos of simplified Chinese cards were 0.27 to 0.29 behind. When only another language has a good picture, 0.15 loses 75 of 466 right cards, 0.20 loses 10, and 0.25 none.

### A card that isn't here

- **Its picture is known** only when that is sure, as quite different pictures come to 0.83: a card within 0.03 of the best match and at least 0.70 alike whose name was read at the top of the card,
  or without a name 0.85, or 0.75 and 0.05 ahead of all other pictures. Cards in other languages with the same artwork are shown with it.
- The name is read only in frames where the card is already known not to be here, so nothing waits for it. Traditional and simplified characters are compared as the same.
- **The language is named** after two equal readings of the text, three times as many as of any other. The app also waits until a number was read twice that no card confirms, or for 12 frames,
  because the number may say that the card is here after all.
- When the text can't be read, it takes a number read three times that shares neither number nor set size with those cards, and has the size of a known set. No language is named then.
- **While cards of a language it can be are still being fetched**, the panel says that, or why they don't come, and never that a card or set is missing.
- The rule for the same artwork (`sharingArtwork`) is the server's too. None of this changes it.

What was learned:

- Artwork alone can't be trusted: cards are reprinted with the same art, and a card that isn't in the data can look convincing.
  On real cards nearly every accept came from artwork and number together.
- Some cards can't be told apart, such as a reprint with only a small stamp. That is what asking is for. The two Classic
  Collections keep the artwork and numbers of the originals, so only their big stamp tells them apart. A stamp that is seen counts;
  one that isn't says nothing (glare, a finger), so the original is never accepted because of that. On cards printed sideways the
  stamp is elsewhere, and those are still asked about.
- The stamp is found by its parts, not its yellow alone: electric cards and old borders are yellow too, though with more blue in
  it. On the 20,676 reference images, and the 737 added with #12, every hit is a stamped card. Shifted by 2%, one gold card (`swsh9tg-TG29`) that reprints
  nothing hit as well. Measure this again after changing `StampDetector`.
- The name alone made too many cards "the same artwork" once there were 20,000: 5,499 pairs by different illustrators, scored
  0.80 to 0.90, are different pictures, apart from a few recoloured ones (the gold Rare Candy).
- Text recognition must be `.accurate`; `.fast` read a fraction of the numbers. Promo codes arrive in pieces ("SVP EN", "001").
- Number only is the weakest route: a misread digit is often another valid promo.
- Finding the outline helps but isn't reliable, so the guide crop is always tried too.
- The plain wide-angle camera starts fastest. It is zoomed so that a card fills the guide at the closest distance the lens can focus.
- The first Vision call is slow, so a dummy frame is run while the camera starts.
- Fingerprints made on the Mac work on the iPhone, as long as the Vision revision and the crop regions are the same. If either changes, raise
  `CardGeometry.version`. That is a new method (`CardRecognizer.method`): all fingerprints on the server have to be made again before the app can scan with it.

## Card data

The cards in English, Japanese and traditional and simplified Chinese, their pictures, prices and the scanner's fingerprints all come from the server.
Nothing about them is in git or in the app. [kortopia-sync](https://github.com/frankbille/kortopia-sync) fills the server: where the cards and pictures
come from is described there, and it makes the fingerprints with `cardtool index` from a commit of this repo that it names. So a change of `index`, or of
how fingerprints are made, has to reach it too.

### The shared folder

`~/Library/Application Support/Kortopia` on the owner's Mac is for what can't be in the repo, shared by all worktrees:

| Folder | What | If it is lost |
|---|---|---|
| `scanner` | The cards, fingerprints and pictures for checking the scanner | `scripts/scanner_data.py` makes them again |
| `scan-photos` | Real camera frames with the right answers | **Gone.** Never delete or change them: they can't be made again, and are the best test there is |
| `card-photos` | Photos of 16 real cards with the right answers in `answers.json`, for trying the scanner on real cards | **Gone.** Never delete or change them: they can't be made again |
| `images` | Pictures of English cards from when the repo made the card data. `scripts/smoke.sh` and `-pictures` show them for the sample cards | The sample cards show name and number |
| `grading-logos` | The grading companies' logos, named by the company's code in lowercase, built into the app when they are there | The company's name is written as text on the label |

- Never delete or replace anything while another session may be working.
- `cardtool` takes turns between worktrees, with a lock on the folder: "waiting for another worktree" is not an error.
- `cards` and `thumbs` aren't used any more. Leave them, and `images`, while an older branch may still be built.
- `KORTOPIA_SHARED` points the scripts to another folder, to try something out.

### Checking the scanner

The checks use the real cards, which `scripts/scanner_data.py` puts in the shared folder. Run it once before the first check, and again for new cards.
It asks no server: it reads the cards and pictures that [kortopia-sync](https://github.com/frankbille/kortopia-sync)'s import has kept on this Mac
(`~/Library/Application Support/kortopia-sync`), with kortopia-sync's own code, which it fetches from GitHub, and makes the fingerprints with this
checkout's `cardtool`. It needs Xcode. The first time takes about 8 minutes, and seconds when nothing is new.

The tests need none of this: they use invented data, and no server or password.

```sh
swift run -c release --package-path Packages/CardScanner cardtool photos      # real camera frames; -v for each one
swift run -c release --package-path Packages/CardScanner cardtool scan 100    # simulated scans; add a prefix such as svp for one set
swift run -c release --package-path Packages/CardScanner cardtool scan 45 --each     # so many of every series
swift run -c release --package-path Packages/CardScanner cardtool scan 400 --unknown # cards left out of the data: any accept is wrong
swift run -c release --package-path Packages/CardScanner cardtool bench       # loading and search time
```

Baseline for `photos`: 48 frames, 44 decided or asked correctly (8 of them by asking: 30th Classic cards whose stamp isn't found, mostly
sideways ones, and a few lookalikes), **0 wrong**, 4 undecided. It replays one saved frame per scan, so it is harsher than live scanning. All languages are always
loaded, and **0 wrong** is what counts in each:

| Check | Scans | Right | Asked | Undecided | Wrong |
|---|---|---|---|---|---|
| `scan 45 --each --language=en` | 856 | 770 | 79, 2 of them without the right card (energies of the trainer kits) | 5 | 0 |
| `scan 300 --language=ja` | 300 | 288 | 10 | 2 | 0 |
| `scan 300 --language=zh-tw` | 300 | 264 | 29 | 7 | 0 |
| `scan 500 --language=zh-cn` | 500 | 362 | 100 | 38 | 0 |
| `scan 500 SI` (two rounds) | 422 | 329 | 75, 1 without the right card | 17 | 0 |
| `scan 500 SH` (two rounds) | 59 | 30 | 27 | 2 | 0 |
| `scan 500 CS4DaC` (two rounds) | 441 | 317 | 85 | 39 | 0 |
| `scan 500 CS2DaC` (two rounds) | 59 | 28 | 29 | 2 | 0 |
| `scan 200 CBB` and `scan 150 CBB` (Gem Packs) | 200 + 150 | 71 + 57 | 117 + 85 | 12 + 8 | 0 |

Many simplified Chinese ones are asked about because the set is mostly trainers and energies with little text on them, so the language can't be read. The right card is then the
only choice. The two kinds of Chinese share pictures and numbers in some sets (SI with CS4DaC, SH with CS2DaC): when the text can't say which kind it is, the app asks instead of
guessing. Gem Pack numbers (four digits before the line, as "2607/07") and the promo numbers "001/30th-P" and "001/SM-P" are read now; the Gem Pack
numbers were measured on small 300 px pictures, not with a real camera. `scan 400 --unknown` (cards left out of the data, so any accept is wrong):
13 of 400 accepted as another card, the same 13 cards as on main. A looked-up card is only used within 0.20 of the best match; without that limit two more were accepted,
Gem Pack cards whose four-digit number names a card of another pack (packs 4 to 7 all print the same numbers, "n/7", so one number names up to four packs, and the bare form
names packs 1 to 3 as well). It only happens when the card itself isn't in the data: in the scans of the packs themselves the card is present and
catches it (0 wrong in 350 scans). Nearly all the rest are a number shared with a card that looks faintly alike. Questions: 125 of the 400, against 23 on main
(per language en 24, ja 33, zh-cn 47, zh-tw 21, against 3, 8, 7, 5), because a number read twice that confirms nothing is asked about now. Simulated scans are easier than
real ones and only good for catching regressions, and there are no real photos of cards from before 2023.

A misread digit can still give a wrong card in a simulated scan, when another card with the same name has that number: COL 62 Magmar is taken for HGSS 2-52 in 5
of 200 scans. The same energy in one trainer kit has several numbers, so there it can be the wrong one of them.

On a Mac: the 56,274 cards load in about 86 ms, and a search takes about 2.5 ms. A frame takes about 62 ms for an English card, and 130 ms for a Japanese or Chinese one, whose text is
read (`scan 200 --alone`, which looks at one frame at a time). The cards take 12 MB of memory, and what Vision loads to read the text 50 MB.

`photos` counts only scans whose right answer is known: confirmed or corrected ones, see "Which scans were right". It shows the unknown ones by themselves, compared
with what the scanner said then. The pictures in `scan-photos` are older than that and their answers were checked by hand, so there all of them count, as with `--checked`.

The app saves the frame of each scan, and of cards it gave up on, in `Documents/scans` on the device, the newest 300. They never leave the device by themselves, also when the results are sent.
To use them, copy the folder to the Mac: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier
dk.frankbille.kortopia --source Documents/scans --destination <folder>`, and run `cardtool photos <folder>`.

### Which scans were right

`log.jsonl` beside the frames says what each saved scan showed and what was done about it (`ScanLogLine`, `SavedScan`). **A right answer is only recorded when somebody did
something that shows it.** Nobody is asked anything, and everything else is unknown: it is neither right nor wrong.

- **The log is only added to.** First a line for the scan (`scan`, `choose` or `abandoned`): the rule, the cards considered and how alike each was, the numbers read, and the versions of the app, iOS and the
  scanner's data. They can't be found again later. Then a line for each thing that happened, naming the frame: `confirmed`, `wrong`, `corrected` with the right card, and `undone`. The last one counts.
  A line of a question or a scan that was given up has `frames` too, since this version. `picked` is a choice in "Which one is it?", which alone says nothing. Lines and rules that a version doesn't know are left out, and logs from before this can still be read.
- **Confirmed** means that a card was added from the scan: probably right, as somebody may add another card than the one they scanned.
- **Corrected** means that the right card was searched for after "Wrong card". Adding it then, or undoing that, changes nothing.

| What happens | What it says about the scan |
|---|---|
| Added from the panel, the larger view, a choice's preview or the scanned cards, also much later | Confirmed |
| A trade is finished | Confirmed for the cards that came in. Nothing for ours, which leave |
| Undo, on the panel or in the scanned cards | Taken back when no copy from that scan is left: one of three undone changes nothing |
| Undo of a trade | Taken back for all the cards that came in |
| The copy is removed on its page or by another device, while the app remembers that it was scanned | Taken back: it may have been a mistake |
| The same after the app was closed | Nothing: it is more likely sold |
| Our scanned copy goes out in a trade | Nothing: the card was there |
| Its version, condition or grading is changed | Nothing: the scanner recognises the card, not the version |
| "Wrong card" | Wrong, whatever was said before. "Cancel" takes that back, and puts back what was added |
| The right card is found in the search | Corrected. "Wrong card" on that one makes the scan wrong again |
| Discarded with the X, removed from the scanned cards, the choices left, a card moved, removed or cancelled in trade mode | Nothing |
| Added on the card's page, from the set or by "+" | Nothing: it doesn't come from the scan |

- **It follows from what is in the portfolio** (`ScanAnswers`, from `Portfolio.additions`), not from each button. So a new way to add or undo needs nothing, as long as it goes through the additions.
- The same card reported again is another saved scan. What is added counts for the one that was on the screen then.
- A card in trade mode keeps the name of its saved scan in the database (`tradeCard.stamp`), so finishing counts also after the app was closed in between.

### Sending the results

A user can say yes to sending what came of their scans to the server, **never the pictures** (`ScanResults`, `ScanResultsFile`, `SentScan`). The rules are the server's, in
["What came of scans"](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#what-came-of-scans).

- **What is sent** has a known answer: confirmed or corrected. Also what the scanner gave up on. "Wrong card" without the right one, and everything else that is unknown, is only sent about a scan that the server has already, so that it
  hears when an answer is taken back.
- **A card that isn't here goes as one that the scanner gave up on** (`gave-up`), as there is no other answer in the contract. With it go the numbers read and the cards considered: for a known picture those that have
  it, as the panel shows them. They are of the last frame that showed the picture, which is also the one that is saved: a blurred one after it says nothing. The contract has no field for the picture being known, the language or the message, so they aren't sent.
- **While any cards are still being fetched, nothing that the scanner gave up on is sent**, also not later. The card may be one of those, the server would count it as a failure of the scanner, and the contract can't
  say otherwise. Such a scan is saved without a `pile`. What counts is what its last frame was compared with (`ScanPipeline.use(_:isWhole:)`). A card that is found meanwhile is sent as always, and `data` says how many
  cards there were.
- **Whose a scan is, is decided when it is scanned.** While the user has said yes, its first line in the log is marked with their `pile`, a random id. Only scans with the user's own pile are ever sent. So these never are: scans from before
  the yes, or while it was turned off, by anybody else, and from before the app had piles. Nobody has to work it out afterwards.
- **A pile belongs to one collection on the server.** When the user deletes what was sent, here or on another device (409), another pile begins, and what was scanned until then stays here for good. It is also the namespace that the ids of
  its scans are made from, so no other phone or user can make the same.
- **The yes, the pile and how far the sending has come** are in `users/<id>/scans/results.json`. It goes when the user signs out, so the next one starts without a yes, and so does the same user. It isn't in backups. If it can't be read or
  saved, that is no yes.
- **Everything that is sent is checked against the forms in the contract** when the message is made, and what the camera has read is only sent as a card number. The server refuses a field it doesn't know. Tests look at the bytes.
- **"Perhaps the server has it"** is saved before a scan is sent. If the answer gets lost and the scan is undone, the server hears of it all the same.
- **When**: when the camera has stopped, 10 seconds after the scanner was left, and when the app is left, after the portfolio's changes. It has nothing to do with the sync: nothing waits for it, and nobody is told when it fails.
- **The question** is a card at the top of the portfolio, not in the first day, nor in a trade, and only when the server takes results. It is decided when the portfolio is opened, so that nothing moves under a finger. In the settings the
  switch asks the same question before it goes on.
- **After a no, nothing is asked of the server about scans**, not even how many there are. The number in the settings is then the last one it said. `GET /server`, which says if it takes any, has nothing about the user in it.

**Testing the scanner on the phone** (`ScanResults.replay`). The app asks the scanner about the saved pictures again, once for each version of the app and the scanner's data, also the first one, and sends what it answers. It is done as
`cardtool photos` does it (`CardRecognizer.replay`), so with one frame. Only compare it with another version's replays, never with what happened in front of the camera.

- Only scans that the server has and whose right card is known. The picture has to be among the 300 that are kept.
- Only while the phone is charging, the app is open and the camera has stopped. It looks before each picture, and goes on from there the next time. Not in the background: iOS doesn't let an app use the graphics chip there.
- 300 take 36 seconds on a Mac. 100 scans are about 83 KB to send, and 100 replays about 73 KB.

## The app

- `App/Logic`: `ScanPipeline` (frames to updates, on its own queue), `ScanModel` (what the scan screen shows), `ScanLog`, `ScanResults` (sending what came of scans), `Portfolio`, `CopyPrice` (what a copy is worth, and who the price is from), `CopyLine`, `CardCopies` and `CopyChoice` (the card's page), `GradingList`, `GradingDraft`, `SlabLabel`, `ChipText` and `LabelCode` (graded copies),
  `ValueHistory` and `ValueGraph` (the value over time), `PortfolioOrder` (searching and the sets), `SetModel` (the set screen), `MasterSet` (every version of its cards), `CardSorting` (the sorting both use), `CardList` (the server's sets),
  `CardSearch` and `CardFinder` with `SearchText` (the search among all cards, by hand and after "Wrong card"), `PriceBook`
  (prices in memory, shared by the screens), `Trade`, `TradePlan`, `TradeLayout` and `ScanLayout`, `SyncModel`, `SignInModel`, `SettingsModel`, `VersionName`, `CardCondition`, `CurrencyModel` and `PriceText`.
- `App/Sources`: `AppModel` knows who is signed in. `Home` is everything that is theirs, made when they sign in and dropped when they sign
  out, so that nothing on the screen or in memory goes on to the next user. `Scan/Scanner` decides when the camera and the recogniser run.
- **The sign-in window is in a framework that isn't linked** (`SignInWindowLoader`): linking `AuthenticationServices` made every start 0.1 seconds
  slower, for something that is used once. Import it nowhere else.
- **The guide is where nothing covers the preview** (`CardGeometry.guide(in:view:clear:)`), and the panel has a fixed height, so the guide
  never moves while scanning. The recogniser gets the same rectangle as is drawn.
- **A found card stays** after it has left the view, and goes when another card has been in view for two updates, or when the user
  discards it. Discarding is not "Wrong card": the log hears nothing, and what was added stays, as does the card in the scanned cards.
- **"Wrong card"** is on the panel, in the line under the set, and in the larger view. It takes back what was added from the scan and opens a search in all cards (`RightCardView`, `CardSearch`), with the cards
  that the scanner also considered to begin with. "Skip" leaves it at that, and so does closing the sheet. "Cancel" is for a tap by mistake: all is as it was.
  - The card that is chosen becomes the result, with its price, as if it had been scanned. While it shows, the scanner may report the wrong one again: that is still the same card in the hand, and changes nothing.
  - It isn't in trade mode, where a wrong card is removed.
- **A card can be chosen by hand too** (`SearchView`), from the magnifier in the top row of the scan screen, and in trade mode from a small glass circle beside the card frame, at its lower end: the same search, rules and rows as after "Wrong card" (`CardSearch`, `CardFinder`, `SearchText`), which now also finds the series and the other names. A series and a set can be chosen from lists, read from the sets on the phone and followed while the search is open, so that a sync's new sets show without opening it again: series A to Z, sets newest first, those without a date last, and a chosen set shows all of its cards in number order. The index of all cards is built once each time the search is opened, and while the search is open a stale one is replaced in the background when the catalog has changed, at most one build at a time and at most one started every two seconds, taking over when it completes; a search never waits for a build, and the cards shown are not searched again underneath the reader. A text that nothing was found for is searched again when there is a newer index. A phone shows one list after another, an iPad the series, the sets and the cards side by side.
  - The card chosen becomes the result on the panel as a scanned one does, but no scan is behind it (`RecentScan.byHand`): nothing is logged or sent, it is listed among the scanned cards like a scanned one, marked with a magnifier, and "Wrong card" isn't offered. In trade mode it goes to the side a scan would be guessed to.
  - **A chosen card is in the hand until it has been away**, by the same line as a scanned one: 5 frames without a card outside a trade, `Trade.away` in one, or another card scanned. That goes for every card chosen while one is held, not only the last, as nobody knows which of them it is. Until then the scanner asks no question that has it among the choices, and in a trade recognising it adds nothing. Every choice by hand adds a card.
  - The scanner reporting the same card while it shows changes nothing, and frames with no card in view never take the choice off the panel. Frames it is undecided about leave the choice standing until the card has been away; after that they count as another card again, as for a scanned one, and a card it really recognises takes the panel over.
  - What is chosen is shown above the results and is one tap away from taken away. The search never opens by itself, and the portfolio's own search is unchanged: it doesn't find series.
- **What was added by scanning** is kept in one place: `Portfolio.additions`, one for each copy, with the scan it came from. The panel, the preview and
  the scanned cards read it, so an undo in one shows in the others. Only in memory, like the scanned cards themselves.
  - It only says what is still true. Each addition is a certain copy: undo takes that one or none, never one that was there before, and when its version is changed on the card's
    page the addition follows.
  - "Added (2)" is what came from this scan. "You have 5" is the portfolio, "You have 5 in total" when some of them came from this scan, and
    nothing when all of them did.
  - The same card scanned again is a row of its own, unmarked, but not right after, while it is still the result, and not if nothing was added
    from the row at the top. A row has a line for each version that was added from it.
  - Once added, "Add" is a status and no longer a button: adding another is "+1" (`AddControls`, on the panel and in the list). A scan ignores
    taps for half a second after a change (`ScanModel.pause`), because the second tap of a double tap lands on what replaced the button.
- **Removing scanned cards** never asks and can be undone, one removal after another, until the next card is scanned. It changes nothing in
  the portfolio.
- **The X in the corner of the panel** (`KeepScanningButton`) discards a found card and leaves the choices, in the same place. The recogniser isn't
  told: it reports a card once until it is gone, so the one just discarded doesn't come back while it stays in view. The
  panel says "Point the camera at a card" meanwhile, not "Looking…".
- **The larger view** (`ScanPreview`) is the same for a choice and for a found card, whose picture on the panel opens it. For a found card it is only a
  closer look: it shares the version with the panel, adds to the same scan, and closing it changes nothing else.
  - The card in it never changes. A card found by the last frame before the scanner stopped isn't shown: `ScanModel.receive` refuses it, and the
    pipeline takes that frame back (`takeBack`), so that the card is reported when it is still there after the view has closed.
- **Choices stay** until the user adds one from its preview or leaves them; nothing the camera sees changes them. The pipeline pauses
  itself meanwhile, because a card recognised then would count as reported and never be reported again. Looking at a card in the preview
  chooses nothing: the recogniser, the log and the recent scans only hear of it when it is added. The choices are also left when the app
  returns to the scanner after 5 minutes away.
- The camera starts at launch, side by side with loading the cards. It stops in the background.
- While nobody is signed in there is no scanner and no camera: both belong to `Home`, begin the moment somebody has signed in, and stop for good at once
  when they sign out (`Scanner.end`).
- **Nothing is scanned while anything is in front of the scanner**, and the camera stops 10 seconds later (`ScannerUse`). That goes for another tab,
  a sheet, an alert, a menu and Control Center alike. Within the 10 seconds the camera is still running when the user is back. After that it
  starts again as soon as what is in front begins to close, while scanning waits until it is gone.
  - No view says that it covers the scanner: `CoverWatcher` asks UIKit what is presented. A new view needs nothing, unless it is drawn
    within the scan screen itself.
  - After 5 minutes away `RootView` closes everything in front of the scanner, also what a new view presents, and turns trade mode off. Views that look at `returns` do it
    themselves, with their own state. The one thing that stays open is signing in again (`Home.again`), and nothing is scanned behind it.
  - The torch is only lit while the camera runs. It comes back with the camera after a look at something, but not after leaving the tab or the app.
- The scan screen is always dark, and so is the app around it while it shows (`preferredColorScheme` in `RootView`).
- **The guide is smaller than the prototype's** (62% of the picture's width on an iPhone, not 72%), to make room for the panel. Replaying the
  real photos shrunk to that size gave the same result: none wrong.
- When recognising fails ten frames in a row the panel says so, and scanning goes on by itself as soon as a frame works again.
- **The settings** (`SettingsView`) open from the gear in the portfolio, and nowhere else: the scan screen has only what is needed while scanning. The account
  is their first section, with the user's picture or letter and name at the top, so that signing out and signing in again are one tap from there. The gear has a mark when the session has ended. When the line at the
  top of the portfolio is used, the sheet opens on signing in at once.
  - The language is changed in iOS. `UIPrefersShowingLanguageSettings` makes iOS show the choice also on a phone with only one language.
  - The sizes are counted each time the screen opens, behind everything else, and the counting stops when it closes.
  - The cards and the newest set are the server's, in all languages, as far as they have come.
  - The sources are what the server's data comes from today: `kortopia-sync` has them. Change the texts when it gets another. The one for graded cards isn't among them, as its name belongs only where its prices are shown. The exchange rates the server
    gets by itself, from the European Central Bank.
- **The portfolio's order** is one saved text, `portfolioSort`: the way of sorting, and "-reversed" when it is turned around. Another way of
  sorting begins in its own start order. Equal cards are always newest first, so they never swap places. By value, cards
  without a price are last, in both directions.
- **The graph comes a moment after the value and the cards**, in a place kept for it (`ValueContent`): the first one after a start can take as long as everything else on the screen. When a finger
  moves, only the dot is drawn again (`Finger`).
- **A set in the portfolio** is a language and a set id, not a name. Its header counts copies, as the total at the top does, and says
  "2 of your 6 cards" while a search hides some of them. It opens the set screen.
- **The language is said in words** on every card that isn't in English, with the set's code, which is printed on those cards and which anybody can read: "Japanese · SV2a" (`CardLabel`, `LanguageSetLine`).
  English cards look as before, except where the user chooses between languages. The names are the server's, in the card's language: it has no English ones for them. VoiceOver reads each in its language.
  - Searching the portfolio finds them by language and code too, and by half and full width letters alike.
  - **An id is never used without its language**: the same id after it is another card in another language, with another price, or none.
- **The set of a card** opens from the card's screen, on top of the card. A card that was opened from its set closes instead, so the two
  never pile up.
- **The set screen** shows our cards of a set, or all its cards, one for each card whatever the number of versions. It can count all versions: see "The master set".
  - The cards are the server's (`CardList`). Until they have come, and for a set it doesn't have, our own cards show, from the portfolio's copies.
  - The set's total is the number of different cards, ours that aren't in the list included, or the printed set size if that is larger.
    Never fewer than we have.
  - A card we don't have shows the price of one copy of its first version, never another version's.
  - **Sorted by value, the order is frozen** (`SetModel.settle`): cards don't move while prices come in or a quantity changes, only
    when the sorting, the choice of cards or the card list changes, and on pull to refresh.

## Development

Needs Xcode and XcodeGen (`brew install xcodegen`). Create your own simulators, `xcrun simctl create "Kortopia iPhone" "iPhone 17 Pro"` and the same
for an iPad, boot them, and delete them afterwards. The scripts take the simulator's id.

- `scripts/test_changed.sh [simulator]` runs what covers the changes since `main`, and nothing else:

| Changed | What runs |
|---|---|
| `Packages/CardScanner` | The scanner's tests; also the app logic's and the app if the library itself changed |
| `Packages/KortopiaKit` | Its tests, the app logic's, the app |
| `App/Logic` | The app logic's tests, the app |
| `App/Sources`, `project.yml` | The app |

- "The app" is `scripts/build.sh <simulator>` and `scripts/smoke.sh <simulator> <output>`, which opens the main screens on sample data, fails if one
  stays empty or the app stops, and leaves pictures in `.build/ui/<output>`. It taps nothing.
- At most one test per core runs at once (`SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` in `scripts/test_areas.sh`). Swift Testing otherwise starts
  every test at once, and a test's time limit counts from then, so on a slow machine the wait for a turn alone could exceed the limit. A plain `swift test`
  doesn't set the variable and doesn't get the limit, so use the scripts. If the setting stops working one day, many tests fail at once with
  "Time limit was exceeded", on a fast machine too.
- **On the owner's iPhone**, only when they offer it: find it with `xcrun devicectl list devices`, build with `xcodebuild -project Kortopia.xcodeproj
  -scheme Kortopia -configuration Release -destination 'platform=iOS,id=<id>' -derivedDataPath .build/dd-phone -allowProvisioningUpdates build`, and
  install with `xcrun devicectl device install app --device <id> .build/dd-phone/Build/Products/Release-iphoneos/Kortopia.app`. That keeps the portfolio.
  Uninstalling the app deletes what hasn't been sent to the server, and the scans saved for testing. If signing fails, the owner has to run it once from Xcode.
- `scripts/try_server.py` runs a server to try the app against, with invented cards in all four languages, a pretend provider and https, and can lose
  answers, end sessions, go away and so on. Its help says how. It needs the server as a jar or an image, and Docker for the
  server's database, a PostgreSQL of its own that is removed afterwards:
  `scripts/try_server.py --image ghcr.io/frankbille/kortopia-server:latest`. When it says READY, trust the CA it printed in the simulator, give the app
  the address and sign in as mira: everything up to scanning then works on invented data. Its fingerprints are invented too; with `--scan` they are made
  from the pictures, so that those can be scanned (not in a simulator, see "Pitfalls"). With `--history 365` there are prices for a year, and copies can be added as if long ago. Its exchange rates are invented and can be changed, and it asks nobody for them. `/graded-price?card=...&version=...&company=psa&grade=9&market=4200` gives a price for a grade in dollars, and takes it away without `market`; with `/graded/none` it is a server from before there were any. Mira has a profile picture, which `/picture` changes, and `/picture/log` shows every header that was sent for it. `/scans?person=mira` is what the server has of her scans, `/log` has the whole of what was sent about them, and with `--no-scans` the server takes none. Never use the owner's own server, or write its address anywhere.
- `scripts/check_strings.sh` makes a Release build and fails on strings without Danish. Run it after changing any text.
- `swift scripts/make_icon.swift` draws the app icon.

GitHub Actions (`.github/workflows/pull-request.yml`) runs the same package tests, and the Release build with the Danish check when the app changed, on
every pull request, drafts included, in about 6 minutes at most. Started by hand it runs everything. It uses Intel Macs (`macos-26-intel`), because for the other
free ones a job can wait longer than it runs. They only have Xcode 26, so Xcode 27, which the app is installed with, is only tested here. Nothing on
GitHub starts the app.

## Launch arguments

- `-preview`: sample portfolio in memory, a found sample card, no camera and no server. DEBUG: `-pictures <folder>` takes the card pictures from the Mac,
  such as `images` in the shared folder. A picture is named `<card id without the language>.high.webp`.
- DEBUG: `-screen scan|trade|trade-list|trade-card|trade-choose|trade-removed|trade-done|trade-attention|trade-finished|trade-undo|trade-changed|found-preview|number-only|wrong-card|search|search-chosen|picked|trade-picked|search-bench|choose|choose-preview|choose-many|looking|unknown-set|recent|denied|portfolio|set|set-card|set-unknown|card|`
  `choose-language|fetching|fetching-no-answer|other-language|other-language-coming|other-language-no-answer|`
  `unknown-set-coming|unknown-set-no-answer|known-picture|known-picture-preview|known-picture-english|known-picture-unread|trade-known-picture|trade-unknown-set-no-answer|`
  `condition-help|portfolio-empty|database-error|address|providers|no-user|settings|currency|sign-in-again|first-sync|no-answer`. The last seven need `-preview`. Without `-preview` it uses the real data.
- DEBUG: `-screen search` is the search by hand open on the scan screen, `search-chosen` the same with a series and a set chosen, `picked` the panel with the card of `-card`
  chosen by hand (`-add YES` adds it too), `trade-picked` the same card in trade mode, and `search-bench` the search measured with 60,000 invented cards.
- DEBUG: `-invented YES` has only cards that don't exist in the portfolio, for pictures that anybody may see: `-screen card -card moss1-012` has one copy, `moss1-034` five in three versions,
  `moss1-051` 40, `moss1-077` a version that isn't in the card list and has no price, and `-screen set -set moss1` is their set. A trade then has invented cards on both sides.
- `-setCount master` is the saved choice to count all versions, only for that start. `-screen set -invented YES -set moss1` then shows cards with something missing, and `-set ja/moss1` a set that can't be counted.
- DEBUG: `-avatar YES` gives the sample user a picture, drawn in code; without it they have their letter.
- DEBUG: `-screen fetching` is the first download, `-share <0 to 1>` how far it is.
- DEBUG: `-history <days>` is how many days the sample portfolio has a value for, 500 without it. 1 is only today, and 0 is none.
- `-valuePeriod week|month|year|all` is the saved choice of period, only for that start, and `-currency USD` the choice of currency. The region is `-AppleLocale en_DK`.
- DEBUG: `-graded none` is the invented cards before there were prices for a grade. Otherwise `moss1-095` in PSA 9 and `moss1-097` in PSA 10 have one.
- DEBUG: `-rates none` is the sample data before any exchange rates have come. The ones it has otherwise are invented.
- DEBUG: `-screen trade` is trade mode with `-trade <n>` cards on each side, 4 without it and 0 for none. `trade-list` is the list on an iPhone, `trade-card` a card on our side opened. Without `-preview`
  it is the user's own comparison, and `-card <id,id>` scans those cards. With `-preview` those are first on our side, and the first is also the latest one scanned.
- DEBUG: `-screen trade-done` is the overview of what finishing does, `trade-attention` with cards of ours that aren't in the portfolio, in another version and
  in another condition, `trade-finished` after confirming, `trade-undo` that closed again, and `trade-changed` after the portfolio changed behind the overview.
- An id without a language in front is an English one, here and for `-card`: `ja/SV2a`.
- DEBUG: `-screen grading` is the card page with the grading sheet open for the first line that isn't graded of `-card`, with `-grade psa/9/00000123` chosen in it, the later parts left out as
  wished. `grading-edit` is the sheet of a graded line, `grading-help` with its help open, and `grading-code` with the camera for the label, where `-code <text>` is read as a QR code,
  `-shopcode <digits>` as a shop's code, and `-camera denied` is the camera turned off.
- DEBUG: on the card screen, `-copy <n>` shows the copy of the n-th line (0 first) in the large picture, and `-no-logos` writes the company's name as text where its logo would be, also when
  logos are built into the app.
- DEBUG: `-screen set` opens the set `-set <id>` (without it `sv03.5`), `set-card` also the page of the card
  `-card <id>`, or its preview when it is missing (without it `sv03.5-151`), and `set-unknown` the set as if the card list didn't have it.
- DEBUG: `-card <id>` picks the sample card that `-screen scan`, `found-preview` and `card` show: `base1-4` has editions. Without it, Eevee.
  With `-screen choose-preview` it is the card whose preview is open, added to the choices if it
  isn't among them; without it, the first choice.
- DEBUG: `-frames <file or folder>` scans JPEG frames from the Mac instead of the camera, 4 seconds each. **Not in the simulator**,
  see below; it is for a device or a Mac that can run Vision.
- DEBUG: `-screen recent -add YES` shows scanned cards with and without copies added, also of two versions.
- DEBUG: `-add YES` adds every found card, and the one in the preview of `-screen choose-preview`. With `-screen found-preview` that is before
  the larger view opens. `-screen scan -add YES`, then `-screen portfolio`, shows that adding is saved.
- DEBUG: `-results ask|on|off|closed`, with `-preview`, is the sample user's answer about sending scan results: none yet (`-screen portfolio` asks), yes, no,
  or yes while the server takes none. `-section scans` scrolls `-screen settings` there.
- DEBUG: `-seen <id,id,...>`, without `-preview` and `-screen`, scans those cards as the recogniser would and saves them, for a signed-in user in the simulator.
  `gave-up` is a card that is never decided, `ask:<id>+<id>` a question between two, and `picture:<id>` one that isn't here but has the picture of this card.

## Pitfalls

- **Vision's feature print does not work in the simulator** (iOS 26.5): "Failed to create espresso context", on the GPU too, and on the
  CPU it gives the same vector for every picture. The app then says that the scanner couldn't start. Try the recogniser on the Mac.

- Vision can also fail on a Mac when several programs use it at once. `cardtool` waits for its turn; don't work around that.
- A simulator that was just created may refuse the first install while the Mac is busy ("Failed to create promise"). Try again.
- As many Vision requests at once as there are cores hang forever, seen on GitHub's 4-core Macs. The app recognises one frame at a time, and
  tests that use Vision belong in a `.serialized` suite.
- The tab bar's glass takes its shade from what is behind it. Coming from the black scan screen to a screen that scrolls but has
  little content, it stayed dark (iOS 26.5 simulator), whatever the colour scheme; `RootView` hides it for a moment to reset it.
- The Keychain isn't there for `swift test`: tests keep keys in memory, and the real one is only tried in the app.
- Safari's page in the sign-in window needs a certificate that the simulator trusts: `xcrun simctl keychain <simulator> add-root-cert <file>`.
- An object that does something when it is created (`AppModel`) belongs in `KortopiaApp`, not in a view's `@State`. Built with Xcode 26, that makes
  and discards one on every re-render; Xcode 27 makes only one, which hides the mistake.
- Run one build at a time in a checkout. After one build, `smoke.sh` can run on two simulators at the same time.
- Xcode may rewrite the `.xcstrings` files when building. If only their formatting changed, that is harmless; commit it.
- After merging branches that both added files, run `xcodegen generate` rather than merging `project.pbxproj` by hand.
- Renovate updates GRDB and the actions, as `renovate.json` says, but not XcodeGen or Xcode, whose versions are in the workflow. GRDB's version in `Package.swift` is
  exact, so that the tests and the app get the same one. `Package.resolved` follows, except its `originHash`, which Swift and Xcode don't mind.

## Not covered by tests

The camera (permission, focus, zoom, torch, rotation), recognition inside the iOS app, the layout of the screens, a finger on the graph, haptics, VoiceOver
announcements, the return to the scanner, stopping the camera, and noticing that the phone is charging. The Keychain, the sign-in window, and noticing that the connection is back.
Reading the code on a slab with a real camera: only what the app does with what was read.
