# Fixtures

`v1.sqlite` is a portfolio database as written by schema version "v1". `opensAVersion1Database` opens a copy of it
with the current code, to show that no owner's data is lost in an upgrade.

It was made in December 2026 with `PortfolioDatabase` itself, owner "mira": two copies of one card and one each of two
others, saved as the server answered them, and then offline an added card, a changed version and a removal that wait in
the queue. `PRAGMA wal_checkpoint(TRUNCATE)` put everything in the one file, which stays in WAL mode, as the app leaves it.

`v2.sqlite` is the same for schema version "v2", which added the shares of each condition, and `opensAVersion2Database` opens a copy of it. Owner "mira": four
copies of three cards with conditions and the shares, saved as the server answered them, and then offline an added card, a changed version and a
removal that wait in the queue.

`v3.sqlite` is the same for schema version "v3", which added the value of each day, and `opensAVersion3Database` opens a copy of it: the same as in `v2.sqlite`,
and three days saved as a sync saves them.

`v4.sqlite` is the same for schema version "v4", which added the comparison of a trade, and `opensAVersion4Database` opens a copy of it: the same as in `v3.sqlite`,
and two cards in the comparison, one of ours and one of theirs.

`v5.sqlite` is the same for schema version "v5", which added gradings, and `opensAVersion5Database` opens a copy of it. It began as a copy of
`v4.sqlite` that the app upgraded: then a graded copy with a number and the list of two invented companies, saved as the server answered them, a
grading of another copy that waits in the queue, and a graded card of ours in the comparison.

`v6.sqlite` is the same for schema version "v6", which added the saved scan that a card of a trade came from, and `opensAVersion6Database` opens a copy of
it. It began as a copy of `v5.sqlite` that the app upgraded: then a card with an invented stamp on their side of the comparison.

`v7.sqlite` is the same for schema version "v7", which added the prices for graded cards and what they were worth each day, and `opensAVersion7Database`
opens a copy of it. It began as a copy of `v6.sqlite` that the app upgraded: then an invented price for the grade of the graded card `en/sv01-005` and
the last day with a graded part, each saved as a sync saves it.

Each new migration adds a new fixture (`v5.sqlite`, ...) with its own test. The old ones are never regenerated,
edited or removed: they stand for databases that are on someone's phone.

`catalog-before-series.sqlite` is a catalog as today's app leaves it, before the migration that adds the series of a set
and the other names of sets and cards. `opensACatalogFromBeforeSeriesAndNames` opens a copy of it as `catalog-1.sqlite`
with the current code, to show that an updated app keeps all of it and starts the cards feed over. Made in December 2026
with `Catalog` and the feeds themselves: 290 invented cards in 9 sets in all four languages, their prices and the exchange
rates, every feed complete. `PRAGMA wal_checkpoint(TRUNCATE)` put everything in the one file, as the app leaves it.
