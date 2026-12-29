# Kortopia for iPhone and iPad

A native app for collectors of physical Pokémon cards. Point the camera at a card to see which one it is and what it is worth, and add it
to your portfolio with one tap. Cards are recognised on the device, also without a connection.

Available in English and Danish. It recognises English cards from 1999 until now.

## Install

1. Open `Kortopia.xcodeproj` in Xcode and connect the device (iOS/iPadOS 26.1 or later, Developer Mode on).
2. Pick the device next to the Kortopia scheme and press Run. The first time, trust the developer
   certificate on the device under Settings > General > VPN & Device Management.
3. The first time, the app asks for the address of your [Kortopia server](https://github.com/frankbille/kortopia-server) and lets you sign in.
   Prices, card pictures and your portfolio come from there.

With a free Apple developer account the app stops opening after 7 days; press Run again to renew it. Your portfolio is kept.
The portfolio is on the server, with a copy on the device. If you delete the app, only changes that haven't been sent yet are lost. The account
screen in the app shows if there are any.

## New cards

`scripts/update_cards.sh` teaches the scanner the cards that have come out since last time. Commit what it changes in `CardData/`, and install the
app again. The server gets new cards, their prices and pictures separately.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works and how to test it.

What the scanner knows about the cards comes from [TCGdex](https://tcgdex.dev), and is made from pictures from there, from
[Pokémon TCG API](https://pokemontcg.io) and from [CardCorpus](https://pokemon.cardcorpus.com). Kortopia is a private hobby project and has nothing to do with Nintendo,
Creatures, GAME FREAK or The Pokémon Company, who own Pokémon and the cards.
