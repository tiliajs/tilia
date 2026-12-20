# Changelog

@tilia/query.

- 2026-12-19 **0.3.0**
  - Add `@tilia/query/vite`: one switch makes a PWA of the app, with a service
    worker, a manifest, and one store for every tab.
  - Add `@tilia/query/worker`, which the plugin uses: `serve` in a `SharedWorker`
    and `shared` in the page.
  - Add `scopes` to `Store.make` and `Store.custom`: a PWA can keep a whole part
    of the data on the device, and answers any query in it with no network.
    `store.scopes` has `kept`, `keep`, `release` and `drop`.
  - Add `store.clear()`, which deletes everything when a person signs out.
  - Add `store.transaction(fn)`: its writes go in one push, and the views change
    once. If `fn` throws, nothing is written.
  - Merge member by member when the app gives no `merge`: a refresh keeps a
    pending edit of another member. Also exported as `Store.byMember({ignore})`.
    **Breaking**
  - Keep a pending remove through a refresh when the app gives no `merge`,
    instead of recording a `removeConflict`. **Breaking**
  - Record a conflict when the merge does not change the write, instead of
    sending it again at each tick. **Breaking**
  - Send one write at a time for each row. A later edit waits for the answer, and
    then starts from the saved row: two quick edits are no conflict any more.
    Every operation of `push` must get an answer. **Breaking**
  - Add the `remote` row to conflict rejections.
  - Add `base` to the operations of `push`: the row that the write started from, so
    a remote can check its revision and find the changed and cleared members.
  - Add `clear` and `remember` to `Binding`, and `clear`, `transaction` and `_alone`
    to `Store`. Code that wraps one of them, or a test that makes one, must have
    these members. **Breaking**
  - Ask two things of a `Kv`: all `set` made in one run of code are kept whole or
    not at all, and a read answers what was written before it. The adapter of
    `@tilia/query/indexeddb` did both already. **Breaking**
  - Store under new tags, `era`, `keep` and one for each kept scope. A `Kv` with a
    fixed list of tags must take them. **Breaking**
  - Fix an import of `@rescript/runtime`, which the package did not install: it
    now imports only `tilia`.
  - Fix a view that did not show what a merge changed in a pending write.
  - Fix a view of `status.rejected` that could read the list while it changed.
  - Fix a list that did not show an edit after its answer aged to `local`.
  - Fix a stored answer that did not show a write made after it and not sent yet.
  - Fix a live list that kept a row after a refused edit, when the row had moved or
    was deleted meanwhile.
  - Fix a `retry` that could lose the write after a late answer.
  - Fix a refused remove that showed an old row again, when the remote had said a
    newer one, and a removed row that showed while its remove waited after a
    conflict.
  - Fix a view that throws: it could stop a write before the outbox, leave an answer
    of the remote half done, or stop a `clear`.
  - Fix a refused write that a read asked before could show again.
  - Fix a new row removed after a `transient` answer: it could stay on the remote.
  - Fix a new row removed while storage is read: it showed again.
  - Add `own` to `Kv`, optional: a worker that the browser froze cannot write over the
    one that took its place.
  - Need tilia 6.0.7.
  - Fix reads that never answered after the browser closed the database.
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
