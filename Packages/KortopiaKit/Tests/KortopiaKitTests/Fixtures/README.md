# Fixtures

`v1.sqlite` is a portfolio database as written by schema version "v1". `opensAVersion1Database` opens a copy of it
with the current code, to show that no owner's data is lost in an upgrade.

Each new migration adds a new fixture (`v2.sqlite`, ...) with its own test. The old ones are never regenerated,
edited or removed: they stand for databases that are on someone's phone.

The `.json` files are trimmed answers from `api.tcgdex.net`, recorded in December 2026.
