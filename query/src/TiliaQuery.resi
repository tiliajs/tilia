/**
 * How strong an answer is. `Partial` and `Local` both come out of local
 * storage and differ only in whether it could certify the answer was the
 * whole answer. `Fresh` means authoritative as of now — not "from the
 * network": a synchronized local store is entitled to say it.
 *
 * A query climbs `Partial -> Fresh -> Local -> Fresh`. Only `tick` lowers a
 * claim, as data ages. `clear` takes every answer back.
 */
type claim = TiliaQuerySchema.claim =
  | @as("partial") Partial
  | @as("local") Local
  | @as("fresh") Fresh

/**
 * Why there is nothing to show. A value, not a sentence: each is a different
 * affordance, and only `Failed` carries prose — the adaptor's.
 *
 * `NoMatch` says the answer set was empty, never that the row does not
 * exist. It carries its claim because an absence ages like any other answer.
 */
@tag("reason")
type reason = TiliaQuerySchema.reason =
  | @as("failed") Failed({message: string})
  | @as("offline") Offline
  | @as("noMatch") NoMatch({claim: claim})

/**
 * A value as seen by the read path: wait, render, or explain.
 *
 * `claim` is a field rather than a constructor so the common case — render
 * whatever we have — does not grow a branch.
 *
 * An empty `Partial` is not a result. It reads as `Loading` while a remote
 * answer is still possible and `NoData({Offline})` otherwise. `array` on a
 * complete but empty query stays `Loaded({data: []})`: an empty list is data.
 * Only `one` projects it into `NoMatch`.
 */
@tag("state")
type loadable<'a> = TiliaQuerySchema.loadable<'a> =
  | @as("loading") Loading
  | @as("loaded") Loaded({claim: claim, data: 'a})
  | @as("noData") NoData({reason: reason})

/**
 * Why the remote refused one write. `Refused` is the rules saying no: the
 * same write may pass once they change. `Invalid` is a fault in what the
 * client sent: it fails each time, so `retry` keeps it and sends nothing.
 */
type kind = TiliaQuerySchema.kind =
  | @as("refused") Refused
  | @as("invalid") Invalid

/**
 * An outbox operation: a local change not yet confirmed by the remote.
 *
 * `base` is the row that the write started from: the one the person changed or
 * removed, or a newer one that the remote said since. A remote reads in it the
 * revision that the person edited, and finds the members that changed or were
 * cleared. It is absent when the store knew no such row, so for a new one. A row
 * edited in place is its own base. `push` gets copies.
 */
@tag("op")
type op<'a> = TiliaQueryStore.op<'a> =
  | @as("upsert") Upsert({value: 'a, base?: 'a})
  | @as("remove") Remove({id: string, base?: 'a})

/**
 * Context for an optimistic operation that was reverted.
 *
 * `edited` is the latest local edit, `base` the value it started from
 * (or the removed value). Failed variants carry the remote's `message` and
 * its `kind`.
 * Conflict variants carry the `remote` row the edit met. It is absent when
 * the remote deleted the row, and on a record stored before 0.3.0.
 *
 * All are snapshots, copied through JSON when the operation was refused:
 * the row moves on, the record does not.
 */
@tag("rejection")
type rejection<'a> = TiliaQueryStore.rejection<'a> =
  | @as("createConflict") CreateConflict({edited: 'a, remote?: 'a})
  | @as("createFailed") CreateFailed({edited: 'a, message: string, kind: kind})
  | @as("updateConflict") UpdateConflict({base: 'a, edited: 'a, remote?: 'a})
  | @as("updateFailed") UpdateFailed({base: 'a, edited: 'a, message: string, kind: kind})
  | @as("removeConflict") RemoveConflict({base: 'a, remote?: 'a})
  | @as("removeFailed") RemoveFailed({base: 'a, message: string, kind: kind})

/**
 * Local context presented when a remote value arrives. `Clean` carries the
 * current value; the other variants name their payloads like `rejection`.
 */
@tag("change")
type change<'a> = TiliaQueryStore.change<'a> =
  | @as("clean") Clean({value: 'a})
  | @as("created") Created({edited: 'a})
  | @as("updated") Updated({base: 'a, edited: 'a})
  | @as("removed") Removed({base: 'a})

/**
 * The vocabulary a store answers in: `read` is what a remote may say,
 * `local` what storage may say, `find` the whole of it, and `write` how a
 * push is answered. Defined, and documented, in `TiliaQuerySchema`.
 */
module Channel = TiliaQuerySchema.Channel

/** Timing the engine owns, in milliseconds. What local storage keeps, and
 for how long, is the store's own business — see `Store.expiry`. */
type expiry = TiliaQueryEngine.expiry = {
  /** Refresh interval for observed non-live queries. Default: 30 s. */
  refresh: float,
  /**
   * How long an unobserved query stays in memory. Eviction closes its find
   * and tells the store to forget the query, but leaves local data intact.
   * Default: 5 min.
   */
  memory: float,
}

/** What both halves must agree on. Resolved once by `make` from the config
 and handed to the store: neither half defaults anything itself. */
type schema<'query, 'a> = TiliaQuerySchema.schema<'query, 'a> = {
  id: 'a => string,
  matches: ('query, 'a) => bool,
  key: 'query => string,
  sort: 'query => array<'a> => array<'a>,
  now: unit => float,
}

/**
 * What a store may do to the engine's rows.
 *
 * `item` is a getter, not the row table: the object it hands back *is* the
 * live one, so merging in place works, while inserting or deleting a key
 * stays unexpressible. Mutate the object in place; write only through
 * `changed`, `removed` and `place`. One live object per id — a store must
 * never keep a second canonical copy.
 *
 * `place` is an optimistic write and keeps its row whether or not a query
 * lists it. `changed` is remote truth and keeps a row only while some query
 * in memory matches it. `clear` forgets every query and every row: a view that
 * still reads a query asks it again. `remember` keeps the lists as they are, and
 * answers with what puts them back, with the rows given as they were: none for a
 * row that is new. `alone` says that the store is alone with its
 * storage, as in the worker of an app.
 */
type binding<'a> = TiliaQueryEngine.binding<'a> = {
  item: string => option<'a>,
  changed: array<'a> => unit,
  removed: array<string> => unit,
  place: 'a => unit,
  clear: unit => unit,
  remember: unit => Map.t<string, option<'a>> => unit,
  alone?: bool,
}

/**
 * What the engine asks of a store. One `find` per query, whatever tier
 * answers it — the engine does not know how many there are, and asks again
 * on every refresh. `forget` says the query left memory, on eviction only.
 * `tick` and `dispose` are the store's half of the heartbeat and of
 * shutdown; the engine runs its own half first and then calls them, so a
 * find is never in flight against a store that has stopped.
 */
type source<'query, 'a> = TiliaQueryEngine.source<'query, 'a> = {
  online: Tilia.signal<bool>,
  find: ('query, Channel.find<'a>) => unit,
  forget: 'query => unit,
  tick: unit => unit,
  dispose: unit => unit,
}

/**
 * A store, as `make` takes it: not a built store but a factory, given the
 * schema the engine resolved and a binding that already works. It hands back
 * its source in the same breath, so neither half ever exists unconnected and
 * a store may use the binding while its own constructor is still running.
 *
 * `'store` is whatever that store offers the application — a plain `unit` if
 * it offers nothing, `Store.t` for the one this package ships. The engine
 * never looks at it.
 */
type store<'query, 'a, 'store> = (schema<'query, 'a>, binding<'a>) => (source<'query, 'a>, 'store)

/**
 * Reactive write state. Read failures are returned through
 * `loadable.NoData({Failed})`.
 */
type status<'a> = TiliaQueryStore.status<'a> = {
  /** Number of ops waiting in the outbox. */
  pending: int,
  /**
   * Contexts for reverted conflicts and definitively rejected writes, in
   * outbox order whatever order the replies arrived in: a cascade is refused
   * cause-first, so working down the list retries the cause before the
   * consequence. At most one rejection per id, and writing to an id clears
   * the one it had. Each is kept in the keyspace until `retry` or `discard`
   * settles it, so a restart brings the list back as it was.
   */
  rejected: array<rejection<'a>>,
}

/** Remote adaptor: the authoritative store behind the network. */
type remote<'query, 'a> = TiliaQueryStore.remote<'query, 'a> = {
  /**
   * App-owned connectivity signal. Update `online.value` as connectivity
   * changes; pending ops are pushed only while online.
   */
  online: Tilia.signal<bool>,
  /**
   * Fetch a query's complete result set. Use `fresh` for periodically
   * refreshed results or `live` for a source that keeps itself fresh.
   */
  fetch: ('query, Channel.read<'a>) => unit,
  /**
   * Push an ordered batch of pending ops. Confirm each op through the
   * channel, or report a transient or definitive failure. An op that gets no
   * answer holds the later writes of its row.
   */
  push: (array<op<'a>>, Channel.write<'a>) => unit,
}

/** Configuration for `make`. Everything here is the engine's; what belongs
 to a store is in the value you give `store`. */
type config<'query, 'a, 'store> = {
  /** Return a unique id for a given value. */
  id: 'a => string,
  /**
   * Return true if a value belongs to a query. Queries must be expressible
   * as pure predicates over one row, and a find must answer with the complete
   * result set: limits, pagination and aggregates do not fit this shape.
   */
  matches: ('query, 'a) => bool,
  /** Where answers come from and where writes go. `Store.make` and
   `Store.custom` are the ones this package ships; any factory of this shape
   will do. */
  store: store<'query, 'a, 'store>,
  expiry?: expiry,
  /** Return the current time in milliseconds. */
  now?: unit => float,
  /** Return a unique key for a given query. */
  key?: 'query => string,
  /** Return a sort function for a given query. */
  sort?: 'query => array<'a> => array<'a>,
  /**
   * A find failed and the read site will not be told, because it still has
   * something to show. Refresh failures land here; a first failure, with
   * nothing behind it, reaches the read site as `NoData({Failed})` instead.
   *
   * There is no error field on `Loaded`: a store can log every failure
   * itself, but it cannot know whether the engine had rows to keep.
   */
  onError?: (~query: 'query, ~message: string) => unit,
}

/**
 * Facts pushed by the remote, such as websocket deliveries. Changed values
 * join and leave matching queries. Remote values are merged with pending
 * changes and win on conflict. Deliveries do not affect query freshness.
 */
type receive<'a> = TiliaQueryStore.receive<'a> = {
  /** These values changed on the server; they replace local clean copies. */
  changed: array<'a> => unit,
  /** These ids were deleted on the server. Ids, never full values. */
  removed: array<string> => unit,
}

/**
 * The scopes that this device keeps whole. See `Store.scopeConfig`.
 */
type scopes = TiliaQueryStore.scopes = {
  /**
   * Each kept scope and what its queries may claim: `Partial` while it
   * downloads, `Local` when it is complete, `Fresh` while it is followed.
   * Reactive, and kept through a restart. Read it in an observer: it is
   * replaced at each change.
   */
  kept: dict<claim>,
  /** Keep this scope whole on this device. */
  keep: string => unit,
  /** Stop. Its rows stay until the next purge. */
  release: string => unit,
  /**
   * Stop, and delete its rows and the answers in it now, also when it was never
   * kept. A row of another kept scope stays.
   */
  drop: string => unit,
}

/** Debug view: which query keys are observed (live) vs cached (idle). */
type canopy = TiliaQueryEngine.canopy = {
  live: array<string>,
  idle: array<string>,
}

type t<'query, 'a> = TiliaQueryEngine.t<'query, 'a> = {
  /**
   * Read the first result of a query (first per `sort`). Answers
   * `NoData({NoMatch})` when the result set is empty. Reactive.
   */
  one: 'query => loadable<'a>,
  /** Read a query's results. Reactive. */
  array: 'query => loadable<array<'a>>,
  /**
   * Time heartbeat, for both halves: refresh, expiry, gc, local purge and
   * push retries all happen here. The engine owns no timers. Call it at
   * least twice per refresh interval.
   */
  tick: unit => unit,
  /**
   * Stop watching connectivity, close every open find — each registered
   * `finally` teardown runs — and then dispose the store. Cached data is
   * left to normal expiry and nothing is written on the way out. Safe to
   * call more than once.
   */
  dispose: unit => unit,
  /** Internal/debug: observed vs idle query keys. */
  _canopy: unit => canopy,
}

/**
 * The store this package ships: a write-through cache with an outbox, a
 * three-way merge, a query registry and local expiry. It is one value the
 * `store` field can take, not a second entry point.
 */
module Store: {
  /** Timing this store owns, in milliseconds. */
  type expiry = TiliaQueryStore.expiry = {
    /** How long an unheld query record remains in local storage after that
     query was last seen. Rows no surviving record, pending operation,
     rejection or kept scope references are removed by the next purge.
     Default: 30 days. */
    local: float,
  }

  /** What this store offers the application. `make` hands it back beside the
   query object. */
  type t<'a> = TiliaQueryStore.t<'a> = {
    /**
     * Optimistically write a value, update matching in-memory queries, and
     * queue the op for remote push.
     */
    upsert: 'a => unit,
    /** Optimistically remove a value by id and queue the op for remote push. */
    remove: string => unit,
    /**
     * Make the writes of `fn` go together: the views hear them once, and the remote
     * gets them in one push. A read in `fn` sees the writes before it. If `fn`
     * throws, nothing is written and the caller gets the exception. `fn` does not
     * wait: await what it needs before. A transaction in a transaction is a part of
     * it. The remote answers each write alone, and a write that it refuses does not
     * take the others back. When the remote has not answered an older write of one
     * of the rows, the transaction and what comes after it wait for that answer.
     */
    transaction: (unit => unit) => unit,
    /** Inbound push from server subscriptions. */
    receive: receive<'a>,
    /** Reactive sync state (tilia object). */
    status: status<'a>,
    /**
     * Queue the refused work again and drop the rejection. The edit is
     * re-applied as an ordinary optimistic write, so its change is computed
     * against the value that stands now rather than the one it was refused
     * against. The work is queued as a copy, so the record stays history even
     * once the row it describes is back in play. Acts only on the exact
     * record it is handed: a rejection already replaced or cleared is a no-op.
     * An `Invalid` rejection fails each time: `retry` keeps it and sends
     * nothing, and only `discard` settles it.
     */
    retry: rejection<'a> => unit,
    /** Drop a rejection without retrying it. Same exact-record rule as `retry`. */
    discard: rejection<'a> => unit,
    /**
     * Absent when the store runs in the page: only a store that is alone with
     * its storage can keep a scope.
     */
    scopes?: scopes,
    /**
     * Delete everything: rows, records, kept scopes, rejections, and the writes
     * that wait.
     * Resolves when storage is empty, rejects when it can still hold something.
     * Warn the person on `status.pending` first.
     */
    clear: unit => promise<unit>,
    /**
     * For library authors. Say that this store is alone with its storage. It
     * reads the kept scopes, then calls back with the era of the storage, and
     * again after each `clear`. Ask nothing of the store before the first call.
     * `stop` ends what runs, and then writes nothing more: another worker takes the
     * storage. `settled` resolves when every choice made before is stored. `late` is for
     * writes to rows that are not in memory: `write` gets the stored rows, and a row
     * that left the device does not come back. `safe` resolves when all that was
     * written before is stored, with `false` if another worker took the storage
     * since. `lost` is called when the store finds that out.
     * `scopes` is absent when the configuration has none. A store that has no storage
     * of its own, as in a page of a worker, answers with nothing.
     */
    _alone: (string => unit, ~lost: unit => unit=?) => option<TiliaQueryStore.alone<'a>>,
  }

  /**
   * A string keyspace, and the whole of what this store asks of
   * persistence. Rows, query records, the outbox, rejections and kept scopes
   * are entries under a tag; what they mean is the store's business. Each kept
   * scope has a tag of its own, so the tags are not a fixed list.
   *
   * All `set` made in one run of code, with no `get` and no `keys` between
   * them, are kept whole or not at all. A read answers what was written before
   * it. Defined, and documented, in `TiliaQueryStore`.
   */
  module Kv = TiliaQueryStore.Kv

  /** A keyspace that forgets when the process does. What `persist` defaults
   to, and the only one this package ships — IndexedDB lives behind
   `@tilia/query/indexeddb`. */
  let memory: unit => Kv.t

  /**
   * The tag rows are kept under: one entry per row, keyed by its id, holding
   * the value as JSON. Documented because whoever writes the keyspace is who
   * can index it — and `lookup` is theirs to write too.
   */
  let rowTag: string

  /** What a find may answer, for a backend that answers when asked. `fresh`
   is the complete result set as of now; `fail` is a message. The weaker
   claims are not here: what the store holds is its own business. */
  type answer<'a> = TiliaQueryStore.answer<'a> = {
    fresh: array<'a> => unit,
    fail: string => unit,
  }

  /**
   * What became of one write. The words are the channel's, in the past
   * tense: `Saved` is `set`, `Conflict` is `conflict`, `Rejected` is
   * `reject`, `Transient` is `retry`.
   *
   * `Conflict` hands back the row the backend holds and keeps the write
   * pending, so it rebases through `merge` and goes again. A write the merge
   * leaves as it was sent is recorded as a conflict instead. `Rejected`
   * refuses this one write and no other, as `Refused` unless its `kind`
   * says `Invalid`. `Transient` says nothing about the
   * write at all — the batch stops there, and everything unanswered goes
   * again later.
   */
  module Outcome = TiliaQueryStore.Outcome

  /** What became of one remove. Its own type, and not a variant of
   `Outcome`: a shared one would let `Saved` answer a remove, which matches
   no operation and hangs it forever. */
  module Removal = TiliaQueryStore.Removal

  /**
   * Connectivity, once per process. Where there is no `addEventListener`
   * there is nothing to listen to, and a process that cannot be told it is
   * offline is treated as online — the alternative is an application that
   * never pushes.
   */
  let online: unit => Tilia.signal<bool>

  /** What `byMember` leaves to the remote. */
  type byMember = TiliaQueryStore.byMember = {
    /** Members the remote owns: they always take the remote value and never
     conflict. */
    ignore?: array<string>,
  }

  /**
   * The three-way merge, member by member, and what `merge` defaults to.
   *
   * On an update, a member the person did not edit takes the remote value,
   * and an edit stands while the remote did not change the same member. One
   * member changed on both sides to different values makes the whole row a
   * conflict. A clean row is replaced by the remote one; a pending create or
   * remove stands.
   *
   * Only the members of the row itself are told apart: a nested object is one
   * value, compared as JSON. A row edited in place is its own base, so it is
   * a conflict: give `upsert` a copy.
   */
  let byMember: byMember => (~change: change<'a>, ~remote: 'a) => bool

  /**
   * The parts of the data that a device can keep whole.
   */
  type scopeConfig<'query, 'a> = TiliaQueryStore.scopeConfig<'query, 'a> = {
    /**
     * The scope this query asks in, if it asks in one. In a kept scope, its
     * answer is the rows of that scope that match, so each row that matches
     * must be in the scope it names.
     */
    scope: 'query => option<string>,
    /**
     * Send what changed in the scope since `stamp`, then each new change, also
     * those this device made. No stamp: the device has nothing, send `whole`.
     * Give all follows one connection: a row that moves between two scopes can
     * stay old over separate ones.
     */
    follow: (string, ~stamp: option<string>, Channel.follow<'a>) => unit,
  }

  /** Configuration for `make`: a backend described by what it does when
   asked. */
  type config<'query, 'a> = {
    /** Answer this query with everything that matches it, or fail. */
    find: ('query, answer<'a>) => unit,
    /** Write one row and say what became of it. */
    upsert: ('a, Outcome.t<'a> => unit) => unit,
    /** Remove one row by id and say what became of it. */
    remove: (string, Removal.t => unit) => unit,
    /** Defaults to `Store.online()`. */
    online?: Tilia.signal<bool>,
    persist?: Kv.t,
    lookup?: ('query, Channel.local<'a>) => unit,
    merge?: (~change: change<'a>, ~remote: 'a) => bool,
    expiry?: expiry,
    /** What a person can keep whole on a device. */
    scopes?: scopeConfig<'query, 'a>,
  }

  /**
   * A store described by what its backend does when asked. Operations are
   * issued one at a time, each waiting for its outcome: that is what lets a
   * batch stop at the first `Transient` with nothing further sent, and it
   * keeps a cascade in the order the outbox holds it.
   */
  let make: config<'query, 'a> => store<'query, 'a, t<'a>>

  /** Configuration for `custom`. */
  type channels<'query, 'a> = {
    remote: remote<'query, 'a>,
    /**
     * Where rows and bookkeeping are kept. Absent means an in-memory
     * keyspace — not a second mode, but the same code path over a dict that
     * forgets when the process does.
     */
    persist?: Kv.t,
    /**
     * An index of your own, for a query the store has no record of. It may
     * answer `partial` with rows it holds, and `local` only when it can
     * certify that they are the whole answer. Without it such a query is
     * answered by a scan, which never can.
     */
    lookup?: ('query, Channel.local<'a>) => unit,
    /**
     * Merge a remote value into the local value in place. Runs inside
     * `Tilia.batch`. Return true when merged; false records the corresponding
     * conflict and keeps the remote value. Default: `byMember({})`.
     */
    merge?: (~change: change<'a>, ~remote: 'a) => bool,
    expiry?: expiry,
    /** What a person can keep whole on a device. */
    scopes?: scopeConfig<'query, 'a>,
  }

  /**
   * A store described by its channels: an adaptor that answers a find when
   * it can, pushes a batch when asked, and may push facts in at any time.
   */
  let custom: channels<'query, 'a> => store<'query, 'a, t<'a>>
}

/**
 * Deterministic JSON serialization (sorted keys); the default `key`.
 * Only meaningful on plain data — no functions, no cycles.
 */
let sortedStringify: 'a => string

/**
 * Build the engine. Values and queries are held in plain JavaScript
 * objects and absence is read as `undefined`, so a value or a query must
 * never be `null` or `undefined` itself.
 *
 * Returns the query object and whatever the store offers beside it.
 *
 * The store this package ships asks two more things of a value, and another
 * store may not: that it survive a JSON round trip unchanged — no functions,
 * no cycles, no class instances, nothing whose identity carries meaning,
 * because persistence needs it and so does every rejection, copied through
 * JSON whether or not persistence is configured — and that the backend
 * preserve the id the client sent.
 */
let make: config<'query, 'a, 'store> => (t<'query, 'a>, 'store)
