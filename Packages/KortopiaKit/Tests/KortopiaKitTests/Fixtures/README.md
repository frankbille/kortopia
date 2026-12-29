# Fixtures

`v1.sqlite` is a portfolio database as written by schema version "v1". `opensAVersion1Database` opens a copy of it
with the current code, to show that no owner's data is lost in an upgrade.

It was made in December 2026 with `PortfolioDatabase` itself, owner "mira": two copies of one card and one each of two
others, saved as the server answered them, and then offline an added card, a changed version and a removal that wait in
the queue. `PRAGMA wal_checkpoint(TRUNCATE)` put everything in the one file, which stays in WAL mode, as the app leaves it.

Each new migration adds a new fixture (`v2.sqlite`, ...) with its own test. The old ones are never regenerated,
edited or removed: they stand for databases that are on someone's phone.
