# Query engine and store

`@tilia/query` is split into two connected halves:

- The **engine** owns reactive rows, query membership, read projection,
  freshness, observation, refresh, and memory eviction.
- A **store** owns where answers come from, optimistic writes, remote
  synchronization, persistence, the outbox, rejections, and local retention.

`make` resolves one shared schema and gives it, together with an already-live
engine binding, to the configured store factory:

```text
make(config)
  -> schema { id, matches, key, sort, now }
  -> store(schema, binding)
  <- [source, applicationStore]
  <- [query, applicationStore]
```

This construction prevents the halves from choosing different ids, keys,
clocks, or membership rules. The engine only knows the store's `Source`; the
store can only change engine rows through its `Binding`.

The package ships one full store with two constructors:

- `Store.make` describes a conventional backend with `find`, `upsert`, and
  `remove`. It is the default application-facing option.
- `Store.custom` describes the same store through remote read/write channels.
  It exists for push and live sources that need channel lifecycle control.

Another store can replace the shipped one by implementing the
`StoreFactory` contract. It may return any application-facing value beside
the query object.

## Shared schema and result shape

Rows are normalized by `id`. Query results hold ids and read the canonical
row object, so one row can belong to several results without creating several
live copies. `matches(query, row)` updates membership when a row changes.

A query must be plain data and describe a full result set:

- `matches` decides membership from one row.
- A fresh find answers with every matching row.
- `sort(query)(rows)` orders that full array.
- `key(query)` identifies the query and defaults to `sortedStringify`.

Limits, pagination, and aggregates cannot be maintained from a per-row
predicate and a replacing full-result delivery, so they are outside this
model.

The shipped store additionally requires rows and queries to survive a JSON
round trip. Rejections are snapshots even without durable persistence, and
rows, records, and outbox entries are JSON in its `Kv`. Values and queries
must not themselves be `null` or `undefined`, and a backend must preserve a
client-supplied id.

## Engine/store seam

The store receives this binding:

- `item(id)` returns the canonical live object, if present.
- `changed(values)` applies remote truth. A row stays in memory only if an
  in-memory query matches it.
- `removed(ids)` removes rows and their in-memory memberships.
- `place(value)` applies an optimistic value and keeps it even when no query
  currently lists it.
- `clear()` closes every find and forgets every query and every row. A view that
  still reads a query asks it again.

The engine receives this source:

- `online` is the connectivity signal.
- `find(query, channel)` may answer one find several times.
- `forget(query)` says memory eviction has released the query.
- `tick()` runs the store's half of the heartbeat.
- `dispose()` closes the store after the engine has closed its finds.

The engine calls its own half first in both lifecycles. On `tick`, claim aging
and memory eviction run before the store's retry and purge work; observed
finds remain active while that purge runs. On `dispose`, the engine closes
every find before it asks the source to shut the store down.

## Claims and no weakening

Every loaded answer has a claim:

```text
partial < local < fresh
```

- `partial` means the store has these matching rows but cannot certify that
  no others exist.
- `local` means the stored result is complete.
- `fresh` means authoritative as of now. It does not mean that the bytes had
  to cross a network; a synchronized store may make this claim.

A find can deliver several tiers in any asynchronous order. A weaker answer
never replaces a stronger one. The engine compares claims before publishing,
and the shipped store applies the same rule before rewriting its query
record. A late partial or local read therefore cannot undo a fresh snapshot
or restore ids that fresh truth removed.

Only `tick()` weakens an answer, and `clear` takes all of them back. When fresh data ages, the engine changes its
claim from `fresh` to `local` and keeps the data. Typical progressions are:

```text
partial -> fresh
local   -> fresh
fresh   -> local -> fresh
```

An empty partial answer has special projection. It proves only that the
store currently holds nothing:

```text
online  -> "loading"
offline -> { state: "noData", reason: "offline" }
```

A complete empty answer is still data for `array`:

```text
{ state: "loaded", claim: "local" | "fresh", data: [] }
```

`one` alone projects that empty array into:

```text
{ state: "noData", reason: { reason: "noMatch", claim } }
```

The claim on `noMatch` matters because an absence ages exactly like a
non-empty answer.

## Find lifecycle

The first read of a query creates one engine entry and asks the source to
find it. The shipped store starts its local read first and starts the remote
read when online:

1. A registered query record names its row ids. Reading those rows can claim
   `local`.
2. An unregistered query normally scans held rows through `matches` and can
   claim only `partial`.
3. An optional `lookup` may use an application-owned index. It may claim
   `local` only when it can certify completeness.
4. The remote answer is reconciled with pending writes, recorded, persisted,
   and delivered as `fresh` or `live`.

The engine does not know which of these tiers exists. It sees one source and
one claim-bearing channel.

Starting a newer non-live find closes the older one. Closing makes every
late callback a no-op and runs the registered teardown once. Finds also close
on `end`, memory eviction, and `dispose`.

## Failure retention

A find failure does not automatically replace useful data:

- With no data to show, failure becomes
  `{ state: "noData", reason: { reason: "failed", message } }`.
- With loaded data, the result and its claim stay visible and
  `onError(query, message)` receives the failure.

The decision uses the projected result. In particular, an empty partial
answer while online still counts as no data, so a failed first remote read is
shown at the read site.

A failed non-live query remains eligible for refresh. `fetchedAt` throttles
attempts, and a hung attempt frees its slot after one refresh interval.

Failure does not close a live find. If it had data, that data remains and
`onError` runs; otherwise the failure is shown. The source may later recover
with another `live` delivery, or call `end` to return the query to periodic
refresh.

## Observation, refresh, and memory

Observation comes from Tilia's dependency graph. Reading a result inside an
observer puts its key in the result dictionary's live canopy; there is no
separate retain API.

On each heartbeat the engine:

1. stamps observed queries with the current time;
2. refreshes eligible observed, online, non-live queries;
3. lowers expired fresh claims to local;
4. evicts queries unseen for `expiry.memory`;
5. calls the store's heartbeat.

The default engine expiry is:

```text
refresh = 30 seconds
memory  = 5 minutes
```

An online fresh result gets an additional `refresh / 8` aging buffer, giving
an in-flight refresh time to arrive without a brief claim change. Offline,
there is no buffer.

Eviction closes the find, calls `source.forget(query)`, drops the in-memory
result and ids, and removes rows no other in-memory query references unless
an optimistic placement still holds them. It does not delete persisted data.

## Live sources and `Store.custom`

`Store.custom` takes a `Remote` whose `fetch` receives a read channel:

- `fresh(values)` replaces the result with a complete authoritative snapshot.
- `live(values)` does the same and marks the find self-maintaining.
- `fail(message)` reports a failure without closing.
- `end()` closes the find and returns a live query to normal refresh.
- `finally(fn)` installs the teardown.

The teardown is a single slot: the last registration wins. It runs exactly
once when the find closes. Registering after closure runs the function
immediately, and every other late callback is ignored.

While a query is live, engine refresh is skipped. Going offline does not end
it because the engine cannot know whether its transport survived. The
adaptor must pause, reconnect, or end its own subscription. On reconnect the
engine restarts non-live finds; a still-live source remains responsible for
itself.

Inbound push facts do not go through a query channel:

```text
store.receive.changed(values)
store.receive.removed(ids)
```

Changed rows are reconciled with pending writes, then join or leave every
matching in-memory query. Removed ids confirm pending removes; against a
pending create or update they record a conflict and preserve the server
deletion. These deliveries do not change query freshness.

## One `Kv` keyspace

The shipped store asks persistence for one string keyspace:

```typescript
type Kv = {
  get(tag, keys, set): void;
  keys(tag, set): void;
  set(tag, key, value): void;
};
```

It keeps all durable state in that keyspace under tags:

- `row` — one JSON row per id; this public tag is `Store.rowTag`
- `query` — query registry records
- `outbox` — ordered optimistic operations
- `rejection` — one record per id, with the sequence of the write it refused
- `keep` — one entry per kept scope, `{scope, stamp?}`
- `in:<scope>` — one entry per row of a kept scope, keyed by the row id
- `era` — the time of the last `clear`, as text. Each one is later than the last

The IndexedDB keyspace has an entry of its own, under `owner`: the number of the worker
that has the storage.

A `Kv` does not interpret any of them. It keeps one promise about them: all `set`
made in one run of code, with no `get` and no `keys` between them, are kept whole
or not at all, and a read answers what was written before it. The store uses it
to write rows with their stamp, and to delete everything in one transaction.

 Omitting `persist` selects
`Store.memory()`, an in-process keyspace using the identical store path.
`@tilia/query/indexeddb` supplies a durable implementation with one object
store and compound key `[tag, key]`.

Persistence is command-only. Its errors cannot be returned through the query
or store protocols. The IndexedDB keyspace reports open and transaction
failures to its own `onError`; reads still answer with nothing and writes are
dropped. The same happens when the browser closes the database, for example
because the person deletes the data of the site.

## Query registry

A query record contains:

```text
key, query, ids, lastSeen
```

The query itself is retained so `matches` can run for records that are only
on disk. `lastSeen` is dated by the find that requested an answer, not by a
late delivery, so a slow reply cannot extend an abandoned query's lifetime.

The running store keeps a write-through registry mirror. During purge,
persisted records fill only keys absent from that mirror; an older persisted
copy cannot overwrite newer in-process truth.

For each held query, membership changes update its record immediately.
Records belonging only to earlier sessions are repaired later by refresh or
purge rather than scanned on every write.

An optimistic row that no real record lists receives a synthetic
`__id:<id>` record. This roots the row temporarily. During purge, a known row
is offered to every real record; matching records adopt it and the synthetic
record is removed. A row not loaded by the current engine keeps its synthetic
root until a later pass can inspect it or local expiry removes it.

## Outbox and optimistic placement

`store.upsert(value)`:

1. clears an existing rejection for that id;
2. computes a `created` or `updated` change from the current base;
3. places the value in engine memory;
4. updates held query memberships and records;
5. writes the row to the keyspace;
6. enqueues and persists an upsert.

`store.remove(id)` similarly clears a rejection, removes the row and its held
memberships immediately, deletes the persisted row, and enqueues a remove
when remote work remains.

The outbox is ordered by a monotonic sequence. Multiple pending edits to one
id coalesce into its existing position and retain their original base.
On boot, persisted entries are parsed, sorted by sequence, reflected in
`status.pending`, and pushed when online.

A row has one write out at a time. What the person does to the row meanwhile waits
in `next` of the same entry, as its last state only: ten quick edits send the first
and the last. `status.pending` counts the row once, and other rows do not wait. The
answer about the first write decides how the second one starts:

| Answer | The write that waits |
|---|---|
| `set` | merged onto the saved row, with the row that was sent as its base; sent at once |
| `removed` | a new row, with no base; sent at once |
| `reject`, `fail` | starts from the base of the first one; sent at once. The refusal is not recorded: this write has the refused edit in it, and gets its own answer |
| `conflict` | both edits are merged onto the row of the remote, and wait for the heartbeat as one write. If `merge` declines, one conflict has the first base and the last edit |
| `retry` | takes the place of the first one, and starts from its base; goes at the heartbeat or with the next write. At once, a remote that always answers `retry` would be asked without end |

At `set`, a merge that declines leaves the waiting edit whole: the person cannot be
in conflict with their own write. A remove that waits on a create goes when the
create is saved, and is dropped when the create is refused. After a `retry` it goes
without a base, because the remote can have saved the create and lost the answer. If
the remote then answers `conflict` with the row, that row becomes the base. After a
restart nothing is in flight, and the two writes go one after the other.

A push that never answers holds its rows until the app starts again.

### Transactions

`store.transaction(fn)` runs `fn` in a tilia `batch`. Memory changes at each write, so a
read in `fn` sees what it wrote (this needs tilia 6.0.7). What the writes store waits in
`sets`, and goes to the keyspace at the end in one run, so it is kept whole or not at
all. If `fn` throws, `sets` is dropped, and the memory is put back: the outbox, the
query records, the rejections, the rows and the lists.

The writes of a transaction share a `group` in the outbox. `sendable` decides what goes
in a push:

- a write that has `next` behind it goes: it is older than the transaction;
- the other writes go in order, until the first one whose group has a row with a `next`;
- that one waits, with its group and all that comes after it. A later write can need
  the rows of the transaction.

So the writes of a transaction are sent together the first time. The group ends there:
an answer such as `conflict` or `retry` concerns each write alone. A later edit of a row
that waits joins its group, and two transactions that share such a row become one group.

One case is left: the remote saves a write, its answer is lost, and the app answers
`retry`. If the person edited the same member again, and the remote checks revisions,
the second edit conflicts with the first one, which is their own.

A remove that waits keeps its original base, the row that the person removed, and
beside it the latest row that the remote said. The second is what a refusal shows
again. The first is what an upsert over the remove starts from: if a person takes
the remove back, what another person changed meanwhile stays.

Every answer, of the remote and of local storage, receives the pending outbox
overlay before display: matching upserts replace or join rows, moved rows leave old results, and
pending removes filter ids out. This prevents optimistic state from
disappearing while a fetch catches up.

## `Store.make`: sequential outcomes

`Store.make` converts three ordinary backend functions into the custom
channel protocol:

```text
find(query, { fresh, fail })
upsert(value, reply)
remove(id, reply)
```

It issues outbox operations one at a time, in order, and waits for one reply
before calling the next backend function. A second reply for the same call is
ignored.

Upsert outcomes:

- `saved(value)` maps to channel `set(value)` and confirms the operation.
- `conflict(value)` maps to `conflict(value)`. The operation is answered but
  remains pending when merge rebases it.
- `rejected(message, kind?)` maps to `reject(id, message, kind?)`, refusing
  only that operation; the sequence continues.
- `transient` maps to `retry()`, stops the sequence, and leaves that operation
  and everything later pending.

Remove outcomes are deliberately separate:

- `removed` confirms the remove.
- `rejected(message)` refuses only that remove, then the sequence continues.
- `transient` stops before any later operation is sent.

The separate removal type prevents a saved row from being used to answer a
remove. Such a value would match no remove operation and leave it hanging.

## Channel write protocol

The lower-level `Store.custom` write channel sends an ordered batch. Each
operation has the `base` it started from, computed from its change when the batch
is built: the base of an update, the latest known row of a remove, nothing for a
create. A remote reads in it the revision that the person edited, and finds the
changed and cleared members. A row edited in place is its own base. Rows in the
batch are copies.

The channel allows these replies:

- `set(value)` confirms one upsert by `id(value)`.
- `removed(id)` confirms one remove.
- `conflict(value)` answers one operation with current remote truth but does
  not settle that operation.
- `reject(id, message, kind?)` definitively refuses one operation. `kind` is
  `"refused"` by default, or `"invalid"` for a fault in what the client sent.
- `retry()` ends the batch and frees every unanswered operation for a later
  attempt.
- `fail(message)` ends the batch and definitively refuses every unanswered
  operation, as `"refused"`.

The first terminal `retry` or `fail` wins. All later callbacks are ignored.
Per-operation outcomes received before it stand; if a backend later rolls
back an acknowledged write, it must send that fact through `receive`.

A conflict is not a rejection by itself. With a successful `merge`, the
local edit is mutated in place, rebased on the remote row, persisted, and
left pending for the next heartbeat. It is not immediately pushed again,
which prevents a permanently conflicting backend from spinning.

An upsert that is equal to what was sent after the merge is recorded as a
conflict: the same write would get the same answer at each heartbeat. The
comparison is with the copy given to `push`, because a delivery can rebase the
write while that push is out. A remove stays pending and off the screen, and goes
again at each heartbeat with the row of the conflict as its `base`.

### The default merge

`Store.byMember({ignore})` is the `merge` of an app that gives none. For an
`updated` change it looks at each top-level member:

| edited = base | remote = base | Result |
| --- | --- | --- |
| yes | any | take the remote value |
| no | yes | keep the edit |
| no | no | conflict, except when edited = remote |

One conflicting member makes the whole row a conflict. Every member is checked
before one is written, so a declined merge leaves `edited` intact for the
rejection. Members compare through `sortedStringify`, and a nested object is
one value. A member missing from `edited` counts as removed by the person.

`clean` takes the remote row. `created` and `removed` keep the local side.
Members in `ignore` always take the remote value, also on `created`.

When the app edits a row in place, `base` and `edited` are one object. The
merge declines, because no member can show an edit.

The outbox holds the reactive row, so a view sees what a merge writes.

If merge declines, the operation leaves the outbox, remote truth is placed,
and a conflict rejection is recorded. `reject` or `fail` also removes the
operation, but restores its base (the latest row of the remote for a remove), or
forgets a rejected create, and records a failed rejection carrying the message and the kind. `retry` on an
`"invalid"` rejection keeps it and queues nothing: the same write would fail
again. A rejection stored before kinds existed is restored as `"refused"`. An unknown-id remove has no local
change or base to preserve, so refusing it clears the operation without
creating a rejection.

## Rejection records

Rejections are contextual history, not queued operations or overlays. Their
variants preserve the local story:

```text
createConflict { edited, remote? }
createFailed   { edited, message }
updateConflict { base, edited, remote? }
updateFailed   { base, edited, message }
removeConflict { base, remote? }
removeFailed   { base, message }
```

At the refusal boundary the whole record is deep-copied through JSON.
Subsequent edits to a live row cannot change the rejection's `base`, `edited`
or `remote` snapshots. `remote` is absent when the remote deleted the row, and
on a record stored before 0.3.0.

`status.rejected` is kept in outbox sequence order regardless of reply order.
This makes a refused cascade appear cause-first. There is at most one
rejection per id; a newer one replaces the existing record in its existing
position. Any new write to that id clears its rejection.

Both resolution methods require the exact record object currently in the
array:

- `retry(rejection)` removes it and reapplies a copy of its edited upsert or
  remove through the ordinary optimistic path. The new change is computed
  against the value that stands now.
- `discard(rejection)` removes only the context.

A stale reference to a replaced or cleared rejection is a no-op.

Each rejection is persisted under the `rejection` tag, keyed by id, with the
sequence of the write it refused. A replacement or a clear rewrites or
deletes that entry, so only `retry`, `discard` or a new write removes it. Boot
reads the entries back into `status.rejected` in sequence order.

## Kept scopes

A scope is a part of the data that the app names. `scopes.scope(query)` says which
one a query asks in, and `scopes.follow` brings the rows of a kept one, then each
change. The answer of a query in a complete scope is the rows of that scope that
match it.

Only a store that is alone with its storage can keep a scope: two stores on one
keyspace could put an old row under a newer stamp. `serve` says so with
`store._alone`, which reads the kept scopes before anything is answered, sent or
purged. So `store.scopes` exists in a page of a worker, and nowhere else.

### State

For a row of a kept scope, storage holds only what the remote said. An edit stays
in the outbox, which stands over each answer. So a refused edit needs no base: the
store reads the row again.

In memory, per kept scope: the stamp, the ids, and the follow. A scope is complete
when it has a stamp; there is no second flag. Its claim is `partial` with no stamp,
`fresh` while the follow is live, and `local` otherwise.

A follow opens at `keep` or at a heartbeat, and only online. It is open until `end`, `lost`, `release`, `drop`, `clear` or `dispose`, or until storage
loses a batch.

### Jobs

Batches of a follow, answers read from a scope, the purge, `keep`, `release` and
`drop` run one after the other. In a store with `scopes`, the answers of the remote
and the deliveries of `receive` wait in the same queue.

A batch, `whole` or `changes`, is written in one run: the rows, their `in:`
entries, the rows that left, and the stamp last. The store then reads the stamp
back. If it is not there, storage lost the run: the store takes the older state of
storage, closes the follow, and does not follow again before the next connection,
start or `keep`. Full storage therefore does not download a scope at each heartbeat.

If a row of a scope is missing in storage, the stamp is deleted and the scope is
downloaded again.

### Who speaks for a row

| Who speaks | Screen | Storage |
| --- | --- | --- |
| the follow of a scope | placed | written |
| a fetched answer, `receive.changed` | placed | not written if a kept scope has the row |
| `receive.removed` | leaves the queries outside its kept scopes | not touched if a kept scope has the row |
| `removed` of a follow | leaves the queries of the scope, stays in an open query outside that lists it | deleted, unless another kept scope has it or such a query lists it |
| `drop`, `lost` | leaves every query, unless another kept scope has it | the same |

A request does not speak for a row that a follow or a `drop` spoke about after it
was sent. The store counts turns for this, so a late answer does not put an old
row under a newer stamp.

A saved write joins at once the complete scopes of the held queries that match it.
The follow can bring it later.

When `removed` names a row whose write is out, the answer to that write decides. A
create or an edit that still waits is a conflict, unless another kept scope has the
row.

### A false `scope`

When a follow becomes live, the ids that the backend gave to each open query of the
scope must be in the scope. One that is not is reported through `onError`. After
that the record of the query is deleted, because the scope answers.

## Clear

`clear` deletes every tag, and writes a new era, in one run of `set`. It then reads
the era back, and rejects if it is not there. Memory is emptied before and after.

What was asked in the era before finds nothing any more: an answer, a read of
storage and the rest of a batch of `Store.make` are ignored. A write made while the
deletes wait for storage is lost too.

## One store for every tab

`@tilia/query/worker` puts a wire in the engine/store seam. The worker runs
`make` with the store of the app, unchanged. A page runs the same engine over a
store that only asks, so the engine still does not know where an answer comes
from.

Worker to page:

- The answer of a query, each time the result of the worker is replaced.
- Every row the store writes through its `binding`, to every page. The engine
  of the page decides whether one of its queries lists it.
- `status`, the connectivity, and failures.
- The kept scopes and their claims. Changes that come together make one message.
- The era, first at each connection, and after each `clear`.

Messages are JSON text: a row is a reactive proxy, which a structured clone
refuses. What one event causes travels as one message and is applied in one
batch.

The worker owns freshness. A page reads a `fresh` answer as `live` and does not
refresh it. When the worker lowers the claim, the page ends its find, and its
next heartbeat asks again.

### The number of the messages

`wire` in `TiliaQueryWorker.res` says which messages this version understands. The
first message of a worker to a page has it, and a page asks nothing before. Workers
use it in the name of their channel. With another number, both do as in a replaced
tab: the page gets `replaced`, keeps its rows, and its writes wait in it.

The message `Era` and its `wire` never change: every version reads them. The same
goes for the name of the channel on which a worker asks another to leave.

Raise it when one side could read a message of the other wrong: a member or a
message that is removed, renamed or has a new meaning, or a new one that must be
understood. A new member that the other side can ignore does not need it. Those
waiting writes are only in the page, and a reload loses them: raise it seldom.

### Writes

A page places its write at once and keeps it until the worker answers `Stored`.
Until then:

- the write stands over each answer, as the outbox does over a snapshot;
- what the worker says about that row is put aside, and applied after `Stored`;
- `status.pending` counts it;
- it is sent again if the worker stops. Sent twice, it has the same effect.

The writes of a transaction travel in one message, with one `Stored` for all. The
worker makes them in a transaction of its own store.

`Stored` comes after a read of the storage that follows the write, so the disk has it,
unless the browser aborted the transaction. If another worker took the storage since,
the write goes to that one instead.

A write carries the row its page showed. If the worker holds a newer one, only
the members the person changed are taken. If it holds none, because it has just
started, that row becomes the base, so an edit does not pass for a create. A row
edited in place has no base, and its value is taken whole.

The row that the page showed can be a write that was refused, when the page had not
heard of it yet. The new write has the refused one in it, so it starts from the row
before that one, or from none when the refused write was a new row.

### Acts and the era

`keep`, `release`, `drop` and `clear` are acts. A page sends an act again until the
worker says that it is stored, and each can be done two times. `clear` has its own
answer, which says whether storage is empty.

A write, a delivery and an act carry the era that the page knew. The worker ignores
one of an earlier era, so nothing that a page made before it heard of a `clear`
reaches the store after it. A page that hears a later era drops its waiting writes
and forgets every row.

A worker can start with an earlier era than its pages know, when storage did not keep
the last one. The pages then keep their writes, which came after that `clear`. A
`clear` asked in the later era is done: the one before it deleted nothing here.

The worker closes the finds of every page before it clears: an open one would ask
again at once, also for a page that is gone.

### Life

- A page that closes says nothing. The worker forgets one that it has not heard
  for `expiry.memory`. A page that only slept is told so, and asks again.
- The browser can stop a worker and tells nobody. A heartbeat with no answer
  since the last one starts another.
- A worker reads the outbox only once it has the Web Lock on the name of its store.
  It asks the one that has the lock to leave. That one takes no more writes, ends a
  `clear` and the changes of its scopes, waits until all is stored, and gives the
  lock back. One that does not answer in 5 seconds is frozen, and its lock is stolen:
  a `clear` of 10,000 rows, the longest of these jobs, took up to 2.4 s in three browsers.
- The 5 seconds decide only how long a tab waits. A worker that has the lock writes a
  new number in storage before it reads anything (`own` of the `Kv`), and each
  transaction that writes checks that number first. A frozen worker that wakes writes
  nothing, hears `lost`, and passes the writes and the acts that it took to the new one.
- The old worker passes the writes and the acts of its pages to the new one over a
  `BroadcastChannel`. A write in flight at that moment can be sent by both. The new
  one tells the old one each era, so a `clear` empties the old tabs too. When an old tab hears its first
  word, it sends again all that has no answer. What the new one heard before is
  ignored, or a write could go over a later one.
- A new worker follows its scopes from its first heartbeat, when the old one has
  stopped writing.

### The Vite plugin

`src/vite.js` gives the page `virtual:tilia-query`. It is the configuration of
the app, or that configuration with `shared` as its store. The file of the
worker is written to `node_modules/.tilia-query`, because Vite bundles a worker
from a path. `sw.js` is written after the build, from the files in the output
folder, and its cache is named by the hash of their content.

## Local purge

The store owns `expiry.local`, defaulting to 30 days. Purge runs on the first
heartbeat after construction and then at most once per `local / 8`. Engine
refresh and memory work still run on every heartbeat.

Purge is mark-and-sweep over the one keyspace:

1. Load query records absent from the current registry mirror.
2. Offer known synthetic rows to real query records and remove adopted
   synthetic roots.
3. Keep records for queries the engine still holds.
4. Delete unheld records older than `expiry.local`.
5. Mark ids listed by surviving records.
6. Mark ids of pending outbox operations, because boot replay still needs
   them.
7. Mark ids of rejections, because they wait on a decision.
8. Mark ids of the rows of kept scopes.
9. Ask `Kv.keys(Store.rowTag)` for every persisted row id.
10. Delete each unmarked row.

Remote write-through never infers row deletion merely because a fresh query
omits an id. It rewrites the query record immediately; purge later deletes
the row only after no retained record, pending operation, rejection or kept scope
reaches it.

## Complexity

The implementation chooses linear scans over indexes:

- a changed row is offered to every in-memory query;
- held registry records are scanned for membership changes;
- a remote result reapplies every pending outbox operation;
- purge walks records and row keys.

This is deliberate for a client cache with dozens of active queries and a
normally short outbox. Hundreds of active queries or a large outbox overlaid
onto frequent live snapshots would need id-to-query and id-to-operation
indexes.

## Known limits

Of `clear`:

- A page that leaves before `clear` resolves can keep everything on the device.
  With 10,000 rows it took 0.4 to 1.7 s in three browsers.
- After the person deletes the data of the site, `clear` rejects until the worker
  starts again.
- In a tab that a new version replaced, `clear` waits for a worker of that version.
  With no new tab open, it never ends.
- With the store in the page, the app clears each tab. A tab that loads during the
  sign-out can miss the message, and keeps its rows. A tab that clears late can
  delete the rows of the next person: one database name for each person avoids it.

Of kept scopes, when all follows share one ordered connection:

- `release`, then `drop` while a write waits: if the write is refused, the row stays
  in storage until `discard`.
- After a `release`, an old record can hide rows offline, until the next connection.
- The report of a false `scope` can be wrong one time.
- A program that stops between two runs of a `release` or a `drop` can leave an
  edited row wrong, until the row changes or is downloaded again.
- A program that stops in the middle of a batch, then a `release`, then a `clear`:
  the id of a row can stay in storage, without the row.
- After a `drop`, a row that no query record listed, such as one whose edit had moved
  it out of its list, can stay in storage until the next purge.
- A follow that sends a row which the queries of the remote hide makes a live list
  keep it as `fresh`.

When follows use separate connections, a row that moves between two kept scopes can
stay old. A fetch asked before a `whole` can also show an old row until the next
refresh.

When an app that was not a PWA becomes one, a tab of the old version still has its
own store on the same database, and can write an old row under a stamp until it
closes. A new database name for the PWA avoids it.

Of several tabs:

- Writes made by two pages while the worker is stopped have no order between the
  pages.
- A tab that slept longer than `expiry.memory` and wakes with no network keeps its old
  lists until the network is back. The worker answers `local`, which is weaker than
  the `fresh` that the list had, so the rows of that answer are not shown.
- A worker that was frozen for more than 5 seconds and wakes writes nothing in storage.
  But it can send a write that the new one sent too. A write made after a `clear` can be lost
  if the old worker was frozen in the middle of that `clear`. If a third version
  opened meanwhile, a frozen worker that waited for the lock can take it from the
  newest one: every tab is told to reload.
- A tab connects again to a worker that is frozen. If the browser then delivers the
  messages of the old connection last, an older edit of a row goes over a newer one.
- A write of an old tab that crosses the first word of the new worker is sent two
  times. Its `base` can then be a row that the remote never had.
- A tab whose worker speaks another version of the messages keeps its new writes in
  memory. A reload loses them.
- One tab removes a row while another edits it, and neither has heard of the other:
  the edit is sent, and the row shows again at the next answer of the remote. If the
  remote never had the row, the `base` of that edit is a row it does not know.

## Runtime output

The root bundle imports `tilia` and nothing else. The worker bundle also
imports the root bundle, the IndexedDB bundle imports nothing, and the Vite
plugin imports only Node modules. Each bundle holds its own copy of the ReScript
runtime helpers it uses: they are pure functions with no state, so two copies
work together. The build fails when a bundle imports anything else.

Bundle rewriting points the generated Tilia import at the package root so the
application and query engine share one Tilia instance and reactive context.

## Hand-written type declarations

`src/index.d.ts`, `src/indexeddb.d.ts`, `src/worker.d.ts` and `src/vite.d.ts`
are written by hand. Nothing
generates them: `esbuild.js` copies each next to its bundle in `dist/`. A
change to a `.resi` that touches the public surface has to be mirrored there.

The only check is `claims-app-ts` compiling against the copy under `strict`.

## Module aliases emit `undefined`

A ReScript module alias inside a module carries the type across and not the
values. `module Kv = TiliaQueryStore.Kv` in `Store` compiles to `Kv:
undefined`. Anything a consumer must call is therefore re-exported as a
value, which is what `Store.memory` is. `Outcome` and `Removal` are types
only, so their `undefined` is harmless.
