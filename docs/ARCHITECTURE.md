# Architecture

Native SwiftUI app (iOS/iPadOS 26.1+, Swift 6) that recognises physical Pokémon cards with the camera and keeps a portfolio of them.

- `Packages/CardScanner`: recognising cards. Camera, recogniser, decision rules, card list and search, and `cardtool`, the command-line
  tool that builds and checks the card data. Knows nothing about portfolios or prices: frames go in, a `Card` comes out.
- `CardData/`: the cards the scanner knows, one pair of files per set. The app bundles the folder. Made by `scripts/update_cards.sh`.
- `Packages/KortopiaKit`: the portfolio (SQLite through GRDB), prices and card images. Knows nothing about the scanner.
- `App/Logic`: what the app decides, without needing iOS. The app compiles it, and so does KortopiaKit's package as the target `AppLogic`
  (a relative link to the folder), only to test it on a Mac. It must build for macOS. This is where the scanner and the portfolio meet.
- `App/Sources`: SwiftUI and what needs iOS.
- `project.yml`: source of truth for `Kortopia.xcodeproj`. Run `xcodegen generate` after adding files.

Both packages also build for macOS, so that `swift test` runs without a simulator.

## Principles

1. **Everything is local and fast.** The app opens on the scanner. Screens show stored data at once, without spinners; prices and images are
   refreshed behind them. Nothing about scanning waits for the network.
2. **Never lose the owner's data.** The device has the only copy. A new version of the app must open data saved by an older one: the
   database has named migrations that are never edited, and a saved file from every version in the tests. Never solve a storage error by
   deleting data; a file that can't be opened is left untouched and the app says so.
3. **A wrong card is worse than no card.** When the scanner can't tell, it asks or keeps looking.
4. **The parts are independent**, so that a change runs only its own tests. `scripts/changed_areas.sh` holds the rules, for this Mac and for
   GitHub, and `scripts/changed_areas_test.sh` tests them.
5. **Modern and native.** Use what iOS offers before building your own, and few dependencies.
6. **Danish matters as much as English.** Every string has both in the same change.

## Decisions

Settled with the owner or learned the hard way; don't undo them by accident.

- **A portfolio entry is a copy** of the card's name, number, set and versions (`SavedCard`), not a reference to the card list. New or
  changed card data can never break a portfolio.
- **Card ids never change or disappear**: language + "/" + the source's id, such as `en/sv01-001`. Prices are looked up by them. `cardtool`
  refuses to drop one, and `scripts/check_card_ids.sh` compares with `main`.
- **Every card has a language** and nothing but the TCGdex tool and price source assumes TCGdex, because Japanese and Chinese cards will be added.
- **One entry per card and version** ("normal", "reverse", "reverse-pokeball"...) with a quantity. The scanner recognises the card, not the version.
- **Card images are copyrighted** and never in the repo. `~/Library/Application Support/Kortopia` on the owner's Mac holds them for all
  worktrees; a build phase copies the small ones into the app. Without them, as on GitHub, the app downloads an image when it is shown and keeps it.
- **Prices**: Cardmarket's trend in euro, else its lowest offer. TCGplayer's dollars are only shown when there is no euro price, and never
  added to euros. The last known price stays when a new one can't be fetched.
