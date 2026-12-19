# Changelog

@tilia/query.

- 2026-12-19 **0.3.0**
  - Merge member by member when the app gives no `merge`: a refresh keeps a
    pending edit of another member. Also exported as `Store.byMember({ignore})`.
    **Breaking**
  - Keep a pending remove through a refresh when the app gives no `merge`,
    instead of recording a `removeConflict`. **Breaking**
  - Add the `remote` row to conflict rejections.
  - Record a conflict when the merge does not change the write, instead of
    sending it again at each tick. **Breaking**
  - Add `@tilia/query/vite`: one switch makes a PWA of the app, with a service
    worker, a manifest, and one store for every tab.
  - Add `@tilia/query/worker`, which the plugin uses: `serve` in a `SharedWorker`
    and `shared` in the page.
  - Fix an import of `@rescript/runtime`, which the package did not install: it
    now imports only `tilia`.
  - Fix a view that did not show what a merge changed in a pending write.
  - Fix a view of `status.rejected` that could read the list while it changed.
  - Fix a list that did not show an edit after its answer aged to `local`.
  - Fix a `retry` that could lose the write after a late answer.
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
