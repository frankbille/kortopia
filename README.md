# Kortopia for iPhone and iPad

A native app for collectors of physical Pokémon cards. Point the camera at a card to see which one it is and what it is worth, and add it
to your portfolio with one tap. Cards are recognised on the device, also without a connection.

Available in English and Danish. It recognises English, Japanese and Chinese cards.

## Install

1. Open `Kortopia.xcodeproj` in Xcode and connect the device (iOS/iPadOS 26.1 or later, Developer Mode on).
2. Pick the device next to the Kortopia scheme and press Run. The first time, trust the developer
   certificate on the device under Settings > General > VPN & Device Management.
3. The first time, the app asks for the address of your [Kortopia server](https://github.com/frankbille/kortopia-server) and lets you sign in.
   The cards, what the scanner needs to know them, prices,
   card pictures and your portfolio come from there, so the first time it takes a while before every card can be scanned.

With a free Apple developer account the app stops opening after 7 days; press Run again to renew it. Your portfolio is kept.
The portfolio is on the server, with a copy on the device. If you delete the app, only changes that haven't been sent yet are lost. The settings
in the app show if there are any.

## Development

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works and how to test it. New cards come from the server by themselves.

- The tests use invented data, and need no server or password.
- To try the app without your own server, `scripts/try_server.py` runs one with invented cards on your Mac. It needs Docker.
- Checking the scanner on real cards needs `scripts/scanner_data.py` to have run once: about 8 minutes, and it needs what
  [kortopia-sync](https://github.com/frankbille/kortopia-sync) has kept on the same Mac.

Kortopia is a private hobby project and has nothing to do with Nintendo,
Creatures, GAME FREAK or The Pokémon Company, who own Pokémon and the cards.
