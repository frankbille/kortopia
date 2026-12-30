# Architecture

Native SwiftUI app (iOS/iPadOS 26.1+, Swift 6) that recognises physical Pokémon cards with the camera and keeps a portfolio of them.
Cards, prices, pictures and the portfolio come from the user's own server ([kortopia-server](https://github.com/frankbille/kortopia-server));
the app keeps a copy and works without a connection.

- `Packages/CardScanner`: recognising cards. Camera, recogniser, decision rules, card list and search, and `cardtool`, the command-line
  tool that builds and checks the card data. Knows nothing about portfolios or prices: frames go in, a `Card` comes out.
- `CardData/`: the cards the scanner knows, one pair of files per set. The app bundles the folder. Made by `scripts/update_cards.sh`.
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
   (Before the release a wipe is accepted when a change needs it, see `CLAUDE.md`.)
3. **A wrong card is worse than no card.** When the scanner can't tell, it asks or keeps looking.
4. **The parts are independent**, so that a change runs only its own tests. `scripts/changed_areas.sh` holds the rules, for this Mac and for
   GitHub, and `scripts/changed_areas_test.sh` tests them.
5. **Modern and native.** Use what iOS offers before building your own, and few dependencies.
6. **Danish matters as much as English.** Every string has both in the same change.

## Decisions

Settled with the owner or learned the hard way; don't undo them by accident.

- **A portfolio entry is a copy** of the card's name, number, set and versions (`SavedCard`), not a reference to the card list. New or
  changed card data can never break a portfolio.
- **Card ids never change or disappear**: language + "/" + the source's id, such as `en/sv01-001`. The server has the same ones: a scanned card
  finds its name, versions, price and picture by its id. `cardtool`
  refuses to drop one, and `scripts/check_card_ids.sh` compares with `main`.
- **Every card has a language** and nothing but the tool that makes `CardData` assumes TCGdex, because Japanese and Chinese cards will be added.
- **One row for each physical copy**, on the phone and on the server. The app shows them as one entry per card and version ("normal", "reverse",
  "reverse-pokeball"...) with a quantity. The scanner recognises the card, not the version.
- **Card images are copyrighted** and never in the repo, nor in the app. The app fetches a picture from the server when it is shown, and keeps it.
  Without a connection a card whose picture isn't on the phone shows its name and number.
- **What the scanner needs stays in the app** (`CardData`): scanning works before anything has come from the server, and without it.
- **Prices**: Cardmarket's trend in euro, else its lowest offer, as the server has them. There are no other prices in the app.
  - **Shown in the currency the user wants**, with the European Central Bank's rates. They are stored, added up and compared in euro. See "The currency prices are shown in".
  - A copy with a condition is worth a share of it. See "What a copy is worth".
  - "–" is a price that hasn't come yet. "No price" is said only when all prices have come and there is none.
- **The condition is Cardmarket's scale**, seven steps, and belongs to the copy, not to the entry. See "The condition of a card".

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

**The files** are in `Application Support/Kortopia`: `users/<id>/portfolio.sqlite`, and in `servers/<hash of the address>/` the cards and prices
(`catalog-<version>.sqlite`) and the pictures. They are two databases so that saving 25,000 cards never makes a change to the portfolio wait. The
second is only a copy: raise the number in its name (`Catalog.version`) when its tables change, and everything is fetched again. A new
table, as the one for the exchange rates, is a migration instead, and what is there stays.

**Deleting the pictures** (`CardImageStore.deleteAll`, in the settings) renames their folder and then removes it, so that all are gone at once and a download
meanwhile harms nothing. Only `pictures` and what a deletion that was cut off has left (`pictures-deleted-…`) are ever touched: the prices and cards are
in the same folder, and the portfolio, what waits to be sent and the saved scans are elsewhere. `PictureDeletionTests` compares every other file before and after.
On a Mac, 40,000 pictures take 1 second to count and 6 to delete. Neither makes a download or the scanner wait.

**The sync** (`Sync/SyncEngine`): the portfolio, then its value for each day, then prices, then cards, page by page. Each page is saved together with the cursor that says how far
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
requests and 1 MB, 0.7 seconds on the same Mac and 5 seconds when every answer takes 60 ms longer. Without anything new it is 5 requests and less than 1 KB, and a day's
new prices are about 130 KB. While the first one runs, the main thread never waited more than 0.3 ms for it, adding a card took 12 ms at most (6 without), and
the scanner was not slower.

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
  add codes, for graded cards for example, while an older one is still in use. The server takes 40 characters.
- **One entry has all copies of a version, whatever their condition**, so everything that counts copies is untouched by it. With one copy the condition is
  set on the card's screen; with several, one row there opens a list with a line for each copy, oldest first, and one for all of them.
- Another copy begins as not set. When there is to be one less and the copies differ, the app asks which one, since only the user knows which card is gone.
  When they are alike it is the newest, without a question.
- A change of condition says nothing about the version, and the other way round, so when two devices change one each, both are kept.
- The help is the last line of the menu with the steps, where somebody who can't choose is already looking.

### What a copy is worth

A copy with a condition is worth a share of the usual price. The rule is the server's, in
["What a copy is worth"](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md), and so are the shares. Where they come from, and how far off they can be, is in
["The price for a condition"](https://github.com/frankbille/kortopia-server/blob/main/docs/DECISIONS.md#the-price-for-a-condition).

- **The rule is in one place**, `ConditionShares` in KortopiaKit, and does exactly what the server does for the value of each day: whole cents, each copy rounded up by itself, then added up. If they differ by a cent, it is a mistake.
- **The app has no shares of its own.** They come with every answer to `/portfolio/sync` and are saved together with the copies and the cursor. Other shares alone count as a change of the portfolio, so all values follow at once. Without
  any, before the first sync or with an older server, every copy has the price as it is. The ones in `SampleData` are only for previews.
- The price that was fetched is never changed, and only copies we have follow their condition: a scan, a choice, a preview and a card missing from a set show the price as it is.
- **A calculated price has "≈" before it**, and VoiceOver says "about". The card's screen then has "Price by condition", a row for each condition among the copies with what it was calculated from ("90% of €325.01"), and the explanation behind a
  question mark. Never call the price from Cardmarket "the near mint price": it isn't for one condition.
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

## The value over time

At the top of the portfolio (`ValueView`): the value now, what prices and what cards have changed since the period began, and a graph. The server works out each day,
and [its documentation](https://github.com/frankbille/kortopia-server/blob/main/docs/API.md#the-value-of-each-day) says what is in one. The phone keeps them in the portfolio's own
database (`portfolioDay`), so they belong to the user and go when they sign out. All sources and currencies are kept, and Cardmarket's in euro are shown.

**The last point is the value now**, the app's own (`Portfolio.totals`), and never the server's value for today. `ValueGraph` puts the two together:

- **What isn't known to come from prices comes from cards**: added, removed, in another condition, or with a first price. The server counts in the same way.
- **The server has today**: its value is replaced by the value now, and its `fromPrices` is what prices did today. So a card added a moment ago without a connection is in "Cards" at once.
- **It doesn't have today**, as just after midnight or before the day's prices: today is one more point, and nothing of its step is from prices, since the phone has the prices of the last day.
- **The days have come, but not the prices**: the days that are newer than the phone's prices are left out, or the graph would go up and down again.
- **The prices have come, but not the days**: the copies added after the last day are cards, and the rest is prices. A copy that was removed meanwhile counts as prices until the days come. It
  is seldom so and doesn't last: the days are asked for before the prices, and again after 3, 15 and 60 seconds when they are behind (`SyncModel.behind`).
- **What the phone can't tell**: when prices for the same day are delivered twice and only the prices or only the days have come, the difference is in "Cards" until the other has. The line is right all the while.
- **No days until all have come once**, and no graph until all prices have: half of either shows changes that never were.
- **A day is the server's**, from midnight to midnight in Central Europe, wherever the phone is (`Day`). If the phone's clock is behind, today is the newest day there is.
- **A missing day is never zero.** The line goes on to the next one, and a period that begins on such a day begins with the last value before it.

**Prices and cards are never added together.** There is an amount for each, with a mark in the colour it has in the graph. The line is the value. The grey under it is what the value would be if no price
had moved since the period began, so a card that is bought lifts both, and only the green between them, or the red, is what prices did. With a finger on the graph, both amounts are until that day.

**The percent is only of prices**: what they did, as a part of the value when the period began and everything that came in since. So 50 kroner more on cards for 100 is 50%, and with another card for
1,000 it is 4.5%. It always has the same sign as the amount, is never below −100%, and works from zero. Without any value at all there is none. Turned down: a part of the first value alone
(many new cards make it enormous, and from zero there is none), and the usual one for funds, day by day (it can say plus when the amount is minus).

**The periods** are the ones shorter than the history, and all of it. The choice is saved as it was made, also while there are too few days for it.

**One rate for the whole graph**, the newest, which the value now is shown with too. With the rate of each day, a change of the exchange rate would look like prices going up or down, and the two amounts
wouldn't add up to the change. So the app never asks for the server's history of rates.

**Quick with years of days**: 1,500 of them are about 50 KB the first time, and then one request of less than 100 bytes. They are read in the background after the
start, and at most 240 points are drawn (`ValueGraph.drawn`), always with the highest and lowest. A finger finds every day all the same.

## The currency prices are shown in

The user chooses it in the settings. Until then, and with "Automatic", it is the one of the phone's region, whatever the language. `CurrencyModel` (`App/Logic`) knows the choice and the rates, and
makes the `PriceText` that everything shows prices with.

- **Only the text is converted.** Prices are stored, added up, sorted and compared in euro. A sum is added up first and converted then, and rounded once, when it becomes text. So a new rate or another currency
  never changes an order, a percent or the shape of the graph.
- **One place turns an amount into text**: `PriceText`, which a view gets from its surroundings (`@Environment(\.priceText)`). It can't be made without a currency, so the compiler finds a place that was forgotten, and
  a change is seen at once on every screen. Anything new that shows money, such as trade mode, adds up in euro and calls `euro` (an amount) or `change` (with a sign).
- **Euro is what is left when there is no rate**, because the prices come in it, so nothing is made up. That is so before the first rates have come, for a region whose currency the bank has no rate for, such as Vietnam, and when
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
  only after 0.8 seconds without a card (`Trade.away`). So two copies need a moment between them, and never lie on top of each other.
- **Both sides have the same prices and rate.** Sums are in whole cents of euro and are converted once. The difference is between the two sums as they are shown (`PriceText.difference`), so that the numbers on the screen add up.
  A card that is read in the middle of a sync, and has prices of a newer day, takes the others along (`PriceBook.load(_:with:)`).
- **Nothing moves under a finger.** Amounts have fixed places, new prices and rates change only the text, and for half a second after the cards have changed places, taps on them do nothing (`ScanModel.pause`).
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
- **The undo** lasts until the next card is scanned in trade mode or the app is closed, as for a card that was removed. So it can never meet a new trade, and the database refuses it if it does. It is offered in the sheet that says what was done, where nothing is scanned: with cards
  on the table the next one could otherwise be scanned at once and end it. After that it is on the panel.
- **A copy that comes back is the same one**: whole rows are put back, with their id, condition, date and place in the order, also with columns that are added to the table later. The server gets a `restore`.
- An undo also brings back a copy that another device removed in the meantime: the user asked for it back.
- Until the portfolio has come for the first time, a trade with a card that isn't there can't be finished: the card would come afterwards and stay.

## Recognising a card

The approach was settled in a prototype and works; build on it rather than researching it again. It uses only Apple's Vision framework.

1. **Crop**: the guide on the screen, and also the card's own outline when one is found that overlaps the guide by more than 60%.
2. **Fingerprint** the artwork and the whole card (`VNGenerateImageFeaturePrintRequest`, revision 2) and compare with every card, brute force.
3. **Read the number**: bottom left on cards since 2017, bottom right before. The corner where the best artwork match has it is read
   first, and the other one only when that didn't confirm a card. The forms are "12/198", "60a/122", "TG1/TG30", "SL1" (also SH, AR, RT)
   and promo codes such as "SVP 45" and "SWSH 1".
4. **Look for the stamp** (`StampDetector`), only when the cards it could be are both with and without the anniversary stamp: a flat
   yellow mouse head with black-tipped ears and a red digit on each cheek. It looks at the colours of the straightened card and
   takes about 2 ms.
5. **Decide** over several frames (`ScanTracker`, where the thresholds are):

| Outcome | Rule |
|---|---|
| Accept by number | The number belongs to one of the 25 best artwork matches, within 0.20 of the best. One frame is enough. |
| Accept by artwork | Similarity of at least 0.70, at least 0.05 ahead of the next card, 4 frames in a row, no conflicting number, and no other card with the same artwork. |
| Accept by number only | The card has no reference image: the same code read 3 times, a code no other card has, no close rival, no clear artwork match. |
| Accept by stamp | The stamp is seen in 2 frames and only one of the cards it could be has one. With two, the question is only between them. |
| Ask | Lookalikes, or cards with the same artwork, stay undecided for 12 frames, or two cards share both artwork and number (and no stamp is seen). |
| Gone | Similarity below 0.60 for 5 frames. The same card can then be scanned again. |

"The same artwork" is decided while scanning (`CardIndex.sharingArtwork`), by comparing the artwork of the card with every other:
similarity of 0.90, 0.80 for cards with the same name, or 0.65 for two cards marked `reprinted`. The mark is set by the download tool on
cards that are printed again (same name, text and illustrator) in a set of reprints, or as a card there is no picture of. Cards with the
same name and number always count, whatever they look like. Two cards known to be drawn by different people need 0.90, as if their
names differed.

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
  `CardGeometry.version` and rebuild all card data (`scripts/update_cards.sh --force`).

## Card data

`CardData/<language>/<set>.json` lists the cards of a set, and `<set>.prints` holds their fingerprints as half-precision numbers, 3 KB per
image. A new set only adds files, so `git` history stays small and the other sets stay as they are (a set can gain a `reprinted` mark
when its cards are printed again). `stamped` marks the cards with the anniversary stamp, from TCGdex and a short list in
`tcgdex.py`, and `illustrator` is there for cards whose name another card has too. The fingerprints stay in half precision in memory too: the files are mapped, and converted a
few rows at a time while searching.

Together, the lists and fingerprints are the **card index**, and it is in git: a new worktree has it, and nothing has to be made again.
What is in it is English cards since 1999, without jumbo cards and the digital game (`tcgp`).

### Adding cards

When a new set is out, or TCGdex has got pictures it lacked:

1. `scripts/update_cards.sh`. It needs ImageMagick (`brew install imagemagick`). It downloads what is new, makes the missing fingerprints, and says what was added; without news it takes half
   a minute and changes nothing.
2. Check the scanner, see below: also cards that were there before can now have a lookalike.
3. Commit the changes in `CardData`, and update the counts here.

- `--refresh` fetches the details of every card again (over 20,000 requests). Otherwise versions and illustrators stay as they were first fetched.
- `--force` makes every fingerprint again. Needed when a picture in `images` was replaced under the same name.
- `Packages/CardScanner/Tools/tcgdex.py` lists the series. It writes a catalog, `.build/catalog/<language>.json`, that doesn't say where it came
  from, and `cardtool` reads only that. A new source needs a tool that writes the same.
- **Before adding another language**, make the names of its pictures its own: `images` and `cards` have no folder per language, the
  names are TCGdex ids, and the Japanese ones may be the same as English ones.

21,439 cards, 21,441 reference images: `CardData` is 68 MB. The server has the same card ids. A card that is only in one of them is still found: one that
the server lacks has no price or picture, and one that the scanner lacks is only on the set's screen.

**Where the pictures come from.** The first of these that has the card is used, one source at a time:

| Source | Name of the picture | Cards | Which card is which |
|---|---|---|---|
| TCGdex | `<id>` | 19,857 | Its own ids. 59 of them are only in its list of files (`assets.tcgdex.net/index.json`), not with the card |
| images.pokemontcg.io | `<id>`, new ones `<id>.pokemontcg` | 876 | `Tools/sources.py`, checked by name |
| CardCorpus | `<id>.cardcorpus` | 675 | `Tools/cardcorpus.json`, one picture for each card, every one checked |

- **A better source wins by itself**: on the day TCGdex has a picture, `update_cards.sh` fetches it, and the card's fingerprint is
  made from it. That works because no picture is ever replaced under the same name. Where a picture from pokemontcg.io has the plain
  name, TCGdex's is called `<id>.tcgdex`. `Tools/test_tcgdex.py` tests this.
- `image` in the lists is TCGdex's address of the picture. Only the tools use it.
- TCGdex sometimes names the wrong illustrator, and the scanner takes two cards by different people for different artwork. `ILLUSTRATORS` in
  `Tools/sources.py` corrects the one that was found: a trainer kit's Piplup, which has the artwork of DP 93.
- **More cards from CardCorpus**: find the card in https://pokemon.cardcorpus.com/v1/cards/english.json by set, number and name, and
  put `picture.front.image` in `Tools/cardcorpus.json`. Look at the picture before committing: the name and the number printed on it have to
  be the card's. In doubt, leave it out.
- pokemontcg.io is closing: its API stops on 1 March 2027, and nobody says what happens to the pictures. We have the ones we use.

Still without a picture (listed in `.build/catalog/missing-images.txt` after an update): one card, MEP 120 (Celebratory Fanfare). It has the
artwork of MEP 028, so the scanner compares with that picture (`SAME_ARTWORK`) and the number tells them apart; without a number it asks. Any
other card without a picture is recognised by its number when that is a code no other card has, and otherwise not at all.

Cards with neither an image nor a usable number are left out. The 30th Classic Collection uses the images of the original printings.

### Sources of pictures that were looked at

For #12, on 28 December 2026, with cards from the list of the 732 that had no picture, MEP 106 among them. None of them grants a right to the
artwork itself, which belongs to The Pokémon Company; that is also so for the two we had. "Cards" is how many of the 732 it has.

| Source | Cards | Pictures | Free, key | What its terms say | Japanese, Chinese |
|---|---|---|---|---|---|
| **TCGdex**, files its API doesn't mention | 53 | 600x825, clean | Free, no key | [FAQ](https://tcgdex.dev/faq): "please be considerate" | Both, Japanese far from complete |
| **CardCorpus** (chosen) | 730 | Clean. Of 23 looked at, 14 are 733x1024 and 9 between 255 and 358 wide, MEP 106 among them (320x446) | Free, no key | [Allowed](https://huggingface.co/datasets/cardcorpus/pokemon-card-pictures/blob/main/LICENSE.md): "They are shared for research and for identifying cards. No licence to them is granted here" | 36,683 Japanese, 21,098 simplified and 16,131 traditional Chinese |
| images.pokemontcg.io (had it already) | 3 more | About 700x990 | Free, no key | No terms to be found. "The Pokémon TCG API is deprecated" | No |
| Scrydex | About 695 | Up to 734x1024, the sharpest | Pictures open; its API costs from $29 a month | [Unclear](https://scrydex.com/terms): not "Use automated systems or excessive request patterns inconsistent with normal commercial usage" and not "redistribute, mirror" | Japanese |
| PkmnCards | About 533 | 733x1024 | Free, no key | [Unclear](https://pkmncards.com/terms/), written for its members: "You may not place undue burden on PkmnCards through the use of automated means" | No |
| Limitless TCG | About 169 | 736x1024 | Free, no key | None found, so unclear | Japanese |
| Serebii | About 170, a guess | 737x1024 | Free, no key | None found, so unclear | Japanese |
| Pokumon | About 20, a guess | 320x447 | Free, no key | None found, so unclear | Japanese |
| pokemon.com | Not tried | Not tried | Free, no key | [Forbidden](https://www.pokemon.com/us/legal/terms-of-use): "Download quantities of content to a database for any reason" | |
| Pokellector | Not tried | Not tried | Free, no key | [Forbidden](https://www.pokellector.com/terms): "You agree not to use automated means to interact with the data we store without written permission" | |
| TCGplayer, also through tcgcsv.com and tcgapi.dev | Not tried | Not tried | No new keys are given | Its terms couldn't be opened. [tcgcsv](https://tcgcsv.com/faq) on the pictures: "For the most part, you can't" | |
| PokéWallet, pokemonpricetracker.com, JustTCG | Not tried | Not tried | A key, so an account | Made for prices. [PokéWallet](https://www.pokewallet.io/terms-conditions), the only one of them with pictures of its own: not "Use automated systems (bots, scrapers) without explicit permission" | Japanese |
| malie.io, eBay, pkmn.gg, Card Codex, PokeTrace | Not tried | Not tried | | Forbidden by their terms or `robots.txt` | |
| Cardmarket, CardTrader, PriceCharting, Bulbapedia, TCG Collector, PokéCardex | Not tried | Not tried | | They turn automatic visitors away, so their terms weren't read | |
| pokemon-card.com (Japan) | None in English | Not tried | Free, no key | [Forbidden](https://www.pokemon-card.com/policy.html): copying data from the site is firmly refused | Japanese |

**Why CardCorpus**: it has nearly all of them, and it is the only one that says itself that its pictures are there to be fetched by programs, for identifying
cards. Our script fetches one a second and only those we lack, because CardCorpus asks not to be crawled for every picture.

What is weak about it: it is new (the project is from 2026), nobody says who is behind it, and it doesn't say where its pictures come
from. A holder of rights can have a picture removed. It can disappear, but then we still have what we fetched, and the fingerprints are in git.

### The shared folder

`~/Library/Application Support/Kortopia` on the owner's Mac is the cache for what can't be in the repo, shared by all worktrees:

| Folder | What | If it is lost |
|---|---|---|
| `images` | Reference images, 1.6 GB | `update_cards.sh` downloads them again |
| `cards` | TCGdex's details of each card | `update_cards.sh` downloads them again |
| `scan-photos` | Real camera frames with the right answers | **Gone.** Never delete or change them: they can't be made again, and are the best test there is |

- Files are only added, so a branch can add cards without disturbing the others. Never delete or replace any while another session may be working.
- `update_cards.sh` and `cardtool` take turns between worktrees, with a lock on the folder: "waiting for another worktree" is not an error.
- `thumbs`, small pictures that the app had inside before the server came, isn't used any more. Leave it while an older branch may still be built.
- `KORTOPIA_SHARED` points the scripts to another folder, to try something out.

### Checking the scanner

```sh
swift run -c release --package-path Packages/CardScanner cardtool photos      # real camera frames; -v for each one
swift run -c release --package-path Packages/CardScanner cardtool scan 100    # simulated scans; add a prefix such as svp for one set
swift run -c release --package-path Packages/CardScanner cardtool scan 45 --each     # so many of every series
swift run -c release --package-path Packages/CardScanner cardtool scan 400 --unknown # cards left out of the data: any accept is wrong
swift run -c release --package-path Packages/CardScanner cardtool bench       # loading and search time
```

Baseline for `photos`: 48 frames, 44 decided or asked correctly (8 of them by asking: 30th Classic cards whose stamp isn't found, mostly
sideways ones, and a few lookalikes), **0 wrong**, 4 undecided. It replays one saved frame per scan, so it is harsher than live scanning. `scan 45 --each`: 856
scans, 766 right, 82 asked, 2 asked without the right card (energies of the trainer kits), 6 undecided, 0 wrong. `scan 400 --unknown`: 2 to 3%
accepted as another card, nearly all on a number shared with a card that looks faintly alike. Simulated scans are easier than real ones and
only good for catching regressions, and there are no real photos of cards from before 2023.

A misread digit can still give a wrong card in a simulated scan, when another card with the same name has that number: COL 62 Magmar is taken for HGSS 2-52 in 5
of 200 scans. The same energy in one trainer kit has several numbers, so there it can be the wrong one of them.

On a Mac: the cards load in about 70 ms, and a search takes about 1 ms.

The app saves the frame of each scan, and of cards it gave up on, in `Documents/scans` on the device, the newest 300. They never leave the device by themselves.
To use them, copy the folder to the Mac: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier
dk.frankbille.kortopia --source Documents/scans --destination <folder>`, and run `cardtool photos <folder>`.

## The app

- `App/Logic`: `ScanPipeline` (frames to updates, on its own queue), `ScanModel` (what the scan screen shows), `ScanLog`, `Portfolio`,
  `ValueHistory` and `ValueGraph` (the value over time), `PortfolioOrder` (searching and the sets), `SetModel` (the set screen), `CardSorting` (the sorting both use), `CardList` (the server's sets), `PriceBook`
  (prices in memory, shared by the screens), `Trade`, `TradePlan`, `TradeLayout` and `ScanLayout`, `SyncModel`, `SignInModel`, `SettingsModel`, `VersionName`, `CardCondition`, `CurrencyModel` and `PriceText`.
- `App/Sources`: `AppModel` knows who is signed in. `Home` is everything that is theirs, made when they sign in and dropped when they sign
  out, so that nothing on the screen or in memory goes on to the next user. `Scan/Scanner` decides when the camera and the recogniser run.
- **The sign-in window is in a framework that isn't linked** (`SignInWindowLoader`): linking `AuthenticationServices` made every start 0.1 seconds
  slower, for something that is used once. Import it nowhere else.
- **The guide is where nothing covers the preview** (`CardGeometry.guide(in:view:clear:)`), and the panel has a fixed height, so the guide
  never moves while scanning. The recogniser gets the same rectangle as is drawn.
- **A found card stays** after it has left the view, and goes when another card has been in view for two updates, or when the user
  discards it. Discarding is not "Wrong card": the log hears nothing, and what was added stays, as does the card in the scanned cards.
- **What was added by scanning** is kept in one place: `Portfolio.additions`, one for each copy, with the scan it came from. The panel, the preview and
  the scanned cards read it, so an undo in one shows in the others. Only in memory, like the scanned cards themselves.
  - It only says what is still true. When a card gets fewer copies elsewhere in the app, the newest additions go first, so that undo never takes
    a copy that was there before; a changed version takes its additions along.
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
  is their first section, so that signing out and signing in again are one tap from there. The gear has a mark when the session has ended. When the line at the
  top of the portfolio is used, the sheet opens on signing in at once.
  - The language is changed in iOS. `UIPrefersShowingLanguageSettings` makes iOS show the choice also on a phone with only one language.
  - The sizes are counted each time the screen opens, behind everything else, and the counting stops when it closes.
  - The cards and the newest set are the scanner's own (`CardData`), not the server's: what can be scanned.
  - The sources are what the server's data comes from today: `kortopia-sync` has them. Change the texts when it gets another. The exchange rates the server
    gets by itself, from the European Central Bank.
- **The portfolio's order** is one saved text, `portfolioSort`: the way of sorting, and "-reversed" when it is turned around. Another way of
  sorting begins in its own start order. Equal cards are always newest first, so they never swap places. By value, cards
  without a price are last, in both directions.
- **The graph comes a moment after the value and the cards**, in a place kept for it (`ValueContent`): the first one after a start can take as long as everything else on the screen. When a finger
  moves, only the dot is drawn again (`Finger`).
- **A set in the portfolio** is a language and a set id, not a name. Its header counts copies, as the total at the top does, and says
  "2 of your 6 cards" while a search hides some of them. It opens the set screen.
- **The set of a card** opens from the card's screen, on top of the card. A card that was opened from its set closes instead, so the two
  never pile up. The card can be removed or change version meanwhile: `Portfolio.current` finds the entry that has its copies now, and
  when there is none, the set has a close button instead of a way back.
- **The set screen** shows our cards of a set, or all its cards, one for each card whatever the number of versions.
  - The cards are the server's (`CardList`). Until they have come, and for a set it doesn't have, our own cards show, from the portfolio's copies.
  - The set's total is the number of different cards, ours that aren't in the list included, or the printed set size if that is larger.
    Never fewer than we have.
  - A card we don't have shows the price of one copy of its first version, never another version's.
  - **Sorted by value, the order is frozen** (`SetModel.settle`): cards don't move while prices come in or a quantity changes, only
    when the sorting, the choice of cards or the card list changes, and on pull to refresh.
  - A tap on a card that we have in several versions asks which one to open. Not with a `Menu`: iOS hides the card while that is open.

## Development

Needs Xcode and XcodeGen (`brew install xcodegen`). Create your own simulators, `xcrun simctl create "Kortopia iPhone" "iPhone 17 Pro"` and the same
for an iPad, boot them, and delete them afterwards. The scripts take the simulator's id.

- `scripts/test_changed.sh [simulator]` runs what covers the changes since `main`, and nothing else:

| Changed | What runs |
|---|---|
| Only `CardData` | The card data's own tests, and that no card id is gone |
| `Packages/CardScanner` | The scanner's tests; also the app logic's and the app if the library itself changed |
| `Packages/KortopiaKit` | Its tests, the app logic's, the app |
| `App/Logic` | The app logic's tests, the app |
| `App/Sources`, `project.yml` | The app |

- "The app" is `scripts/build.sh <simulator>` and `scripts/smoke.sh <simulator> <output>`, which opens the main screens on sample data, fails if one
  stays empty or the app stops, and leaves pictures in `.build/ui/<output>`. It taps nothing.
- **On the owner's iPhone**, only when they offer it: find it with `xcrun devicectl list devices`, build with `xcodebuild -project Kortopia.xcodeproj
  -scheme Kortopia -configuration Release -destination 'platform=iOS,id=<id>' -derivedDataPath .build/dd-phone -allowProvisioningUpdates build`, and
  install with `xcrun devicectl device install app --device <id> .build/dd-phone/Build/Products/Release-iphoneos/Kortopia.app`. That keeps the portfolio.
  Uninstalling the app deletes what hasn't been sent to the server, and the scans saved for testing. If signing fails, the owner has to run it once from Xcode.
- `scripts/try_server.py` runs a server to try the app against, with invented cards, a pretend provider and https, and can lose answers, end sessions,
  go away and so on. Its help says how. It needs the server as a jar or an image, and Docker for the
  server's database, a PostgreSQL of its own that is removed afterwards. With `--history 365` there are prices for a year, and copies can be added as if long ago. Its exchange rates are invented and can be changed, and it asks nobody for them. Never use the owner's own server, or write its address anywhere.
- `scripts/check_strings.sh` makes a Release build and fails on strings without Danish. Run it after changing any text.
- `swift scripts/make_icon.swift` draws the app icon.

GitHub Actions (`.github/workflows/pull-request.yml`) runs the same package tests, and the Release build with the Danish check when the app changed, on
every pull request, drafts included, in about 6 minutes at most. Started by hand it runs everything. It uses Intel Macs (`macos-26-intel`), because for the other
free ones a job can wait longer than it runs. They only have Xcode 26, so Xcode 27, which the app is installed with, is only tested here. Nothing on
GitHub starts the app.

## Launch arguments

- `-preview`: sample portfolio in memory, a found sample card, no camera and no server. DEBUG: `-pictures <folder>` takes the card pictures from the Mac,
  such as `images` in the shared folder.
- DEBUG: `-screen scan|trade|trade-list|trade-card|trade-choose|trade-removed|trade-done|trade-attention|trade-finished|trade-undo|trade-changed|found-preview|choose|choose-preview|choose-many|looking|unknown-set|recent|denied|portfolio|set|set-card|set-unknown|card|`
  `conditions|condition-help|portfolio-empty|database-error|address|providers|no-user|settings|currency|sign-in-again|first-sync|no-answer`. The last seven need `-preview`. Without `-preview` it uses the real data.
- DEBUG: `-history <days>` is how many days the sample portfolio has a value for, 500 without it. 1 is only today, and 0 is none.
- `-valuePeriod week|month|year|all` is the saved choice of period, only for that start, and `-currency USD` the choice of currency. The region is `-AppleLocale en_DK`.
- DEBUG: `-rates none` is the sample data before any exchange rates have come. The ones it has otherwise are invented.
- DEBUG: `-screen trade` is trade mode with `-trade <n>` cards on each side, 4 without it and 0 for none. `trade-list` is the list on an iPhone, `trade-card` a card on our side opened. Without `-preview`
  it is the user's own comparison, and `-card <id,id>` scans those cards.
- DEBUG: `-screen trade-done` is the overview of what finishing does, `trade-attention` with cards of ours that aren't in the portfolio, in another version and
  in another condition, `trade-finished` after confirming, `trade-undo` that closed again, and `trade-changed` after the portfolio changed behind the overview.
- DEBUG: `-screen set` opens the set `-set <id after the language>` (without it `sv03.5`), `set-card` also the preview of the missing card
  `-card <id>` (without it `sv03.5-151`), and `set-unknown` the set as if the card list didn't have it.
- DEBUG: `-card <id>` picks the sample card that `-screen scan`, `found-preview` and `card` show: `base1-4` has editions. Without it, Eevee.
  With `-screen choose-preview` it is the card whose preview is open, added to the choices if it
  isn't among them; without it, the first choice.
- DEBUG: `-frames <file or folder>` scans JPEG frames from the Mac instead of the camera, 4 seconds each. **Not in the simulator**,
  see below; it is for a device or a Mac that can run Vision.
- DEBUG: `-screen recent -add YES` shows scanned cards with and without copies added, also of two versions.
- DEBUG: `-add YES` adds every found card, and the one in the preview of `-screen choose-preview`. With `-screen found-preview` that is before
  the larger view opens. `-screen scan -add YES`, then `-screen portfolio`, shows that adding is saved.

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
announcements, the return to the scanner and stopping the camera. The Keychain, the sign-in window, and noticing that the connection is back.
