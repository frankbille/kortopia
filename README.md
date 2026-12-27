# Kortopia for iPhone and iPad

A native app for collectors of physical Pokémon cards. Point the camera at a card to see which one it is and what it is worth, and add it
to your portfolio with one tap. Cards are recognised on the device, also without a connection.

Available in English and Danish. It recognises English cards from 1999 until now.

## Install

1. Open `Kortopia.xcodeproj` in Xcode and connect the device (iOS/iPadOS 26.1 or later, Developer Mode on).
2. Pick the device next to the Kortopia scheme and press Run. The first time, trust the developer
   certificate on the device under Settings > General > VPN & Device Management.

With a free Apple developer account the app stops opening after 7 days; press Run again to renew it. Your portfolio is kept.
Don't delete the app to fix a problem: the portfolio is only on the device, and would be deleted with it.

## New cards

`scripts/update_cards.sh` adds the cards that have come out since last time. Commit what it changes in `CardData/`, and install the app again.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works and how to test it.

Card data and prices come from [TCGdex](https://tcgdex.dev), and some card pictures from [Pokémon TCG API](https://pokemontcg.io). Kortopia is a private hobby project and has nothing to do with Nintendo,
Creatures, GAME FREAK or The Pokémon Company, who own Pokémon and the cards.
