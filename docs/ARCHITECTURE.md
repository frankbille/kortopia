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

## The app

- `App/Logic`: `ScanPipeline` (frames to updates, on its own queue), `ScanModel` (what the scan screen shows), `ScanLog`, `Portfolio`,
  `PriceBook` (prices in memory, shared by both screens), `VersionName` and `PriceText`.
- `App/Sources`: `AppModel` puts it together; `Scan/Scanner` decides when the camera and the recogniser run.
- **The guide is where nothing covers the preview** (`CardGeometry.guide(in:view:clear:)`), and the panel has a fixed height, so the guide
  never moves while scanning. The recogniser gets the same rectangle as is drawn.
- **A found card stays** after it has left the view, and goes when another card has been in view for two updates.
- The camera starts at launch, side by side with loading the cards. It stops in the background, and 10 seconds after leaving the tab.
- The scan screen is always dark, with the bright accent colour.

Prices are refreshed when a scanned card's are an hour old, when the portfolio is shown and they are a day old, and on pull to refresh.

## Checking the scanner

The app keeps the frames of what it recognised, asked about or gave up on in `Documents/scans`, the newest 300, not backed up.
`cardtool photos <folder>` replays such a folder (by default `~/Library/Application Support/Kortopia/scan-photos`). Any wrong answer is
a regression.

## Launch arguments

- `-preview`: sample portfolio in memory, a found sample card, no camera and no network.
- DEBUG: `-screen scan|choose|looking|unknown-set|recent|denied|portfolio|card|portfolio-empty|database-error`. Without `-preview`
  it uses the real data.
- DEBUG: `-frames <file or folder>` scans JPEG frames from the Mac instead of the camera, 4 seconds each. **Not in the simulator**,
  see below; it is for a device or a Mac that can run Vision.
- DEBUG: `-add YES` adds every found card. `-screen scan -add YES`, then `-screen portfolio`, shows that adding is saved.

## Pitfalls

- **Vision's feature print does not work in the simulator** (iOS 26.5): "Failed to create espresso context", on the GPU too, and on the
  CPU it gives the same vector for every picture. The app then says that the scanner couldn't start. Try the recogniser on the Mac.

## Not covered by tests

The camera (permission, focus, zoom, torch, rotation), recognition inside the iOS app, the layout of the screens, haptics, VoiceOver
announcements, the return to the scanner and stopping the camera.
