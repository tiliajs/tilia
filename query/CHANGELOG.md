# Changelog

@tilia/query.

- 2026-12-11 **0.2.0**
  - Add a rejection `kind`, `"refused"` or `"invalid"`. An invalid write cannot be retried.
- 2026-10-16 **0.1.1**
  - Fix a rejected write: it stays in the keyspace until `retry` or `discard`
    settles it, so `status.rejected` comes back after a restart.
- 2026-09-26 **0.1.0**
  - Add the first release: query engine with reactive results, freshness, and
    query lifetime.
  - Add `Store.make` with write-through cache, ordered outbox, conflict
    handling, and local retention.
  - Add `@tilia/query/indexeddb` for an IndexedDB-backed `Kv`.
