// TypeScript mirror of TiliaQuery.resi — keep both in sync.
import type { Signal } from "tilia";

/**
 * How strong an answer is. `partial` and `local` both come out of the store
 * and differ only in whether it could certify the answer was the whole
 * answer. `fresh` means authoritative as of now — not "from the network": a
 * synchronized store is entitled to say it.
 *
 * A query climbs `partial -> fresh -> local -> fresh`. Only `tick` lowers a
 * claim, as data ages. `clear` takes every answer back.
 */
export type Claim = "partial" | "local" | "fresh";

/**
 * Why there is nothing to show. A value, not a sentence: each is a different
 * affordance, and only `failed` carries prose — the store's.
 *
 * `noMatch` says the answer set was empty, never that the row does not
 * exist. It carries its claim because an absence ages like any other answer.
 */
export type Reason =
  | "offline"
  | { reason: "failed"; message: string }
  | { reason: "noMatch"; claim: Claim };

/**
 * A value as seen by the read path: wait, render, or explain.
 *
 * `claim` is a field rather than a state of its own, so the common case —
 * render whatever we have — does not grow a branch.
 *
 * An empty partial answer is not a result. It reads as `"loading"` while a
 * remote answer is still possible and `{noData, offline}` otherwise. `array`
 * on a complete but empty query stays `{loaded, data: []}`: an empty list is
 * data. Only `one` projects it into `noMatch`.
 */
export type Loadable<T> =
  | "loading"
  | { state: "loaded"; claim: Claim; data: T }
  | { state: "noData"; reason: Reason };

/**
 * An outbox operation: a local change not yet confirmed by the remote.
 *
 * `base` is the row that the write started from: the one the person changed or
 * removed, or a newer one that the remote said since. A remote reads in it the
 * revision that the person edited, and finds the members that changed or were
 * cleared. It is absent when the store knew no such row, so for a new one. A row
 * edited in place is its own base. `push` gets copies.
 */
export type Op<T> =
  | { op: "upsert"; value: T; base?: T }
  | { op: "remove"; id: string; base?: T };

/**
 * Why the remote refused one write. `refused` is the rules saying no: the
 * same write may pass once they change. `invalid` is a fault in what the
 * client sent: it fails each time, so `retry` keeps it and sends nothing.
 */
export type RejectionKind = "refused" | "invalid";

/**
 * Context for an optimistic operation that was reverted.
 *
 * `edited` is the latest local edit, `base` the value it started from (or
 * the removed value). Failed variants carry the remote's `message` and its
 * `kind`. Conflict variants carry the `remote` row the edit met. It is absent
 * when the remote deleted the row, and on a record stored before 0.3.0.
 *
 * All are snapshots, copied through JSON when the operation was refused:
 * the row moves on, the record does not.
 */
export type Rejection<T> =
  | { rejection: "createConflict"; edited: T; remote?: T }
  | { rejection: "createFailed"; edited: T; message: string; kind: RejectionKind }
  | { rejection: "updateConflict"; base: T; edited: T; remote?: T }
  | { rejection: "updateFailed"; base: T; edited: T; message: string; kind: RejectionKind }
  | { rejection: "removeConflict"; base: T; remote?: T }
  | { rejection: "removeFailed"; base: T; message: string; kind: RejectionKind };

/**
 * Local context presented when a remote value arrives. `clean` carries the
 * current value; the others name their payloads like `Rejection`.
 */
export type Change<T> =
  | { change: "clean"; value: T }
  | { change: "created"; edited: T }
  | { change: "updated"; base: T; edited: T }
  | { change: "removed"; base: T };

/**
 * Read channel handed to `Remote.fetch`.
 *
 * `fresh` publishes a complete result set, replacing the previous one.
 * `live` does the same and declares that the source keeps the result fresh,
 * so periodic refresh is skipped. Both claim `fresh`: `live` adds
 * maintenance, not strength.
 *
 * `fail` publishes a failure without closing the find, so a live source can
 * recover. `end` closes it and returns a live query to periodic refresh.
 * `finally` registers the teardown, run once when the find closes. Callbacks
 * on a closed find are ignored.
 */
export type ReadChannel<T> = {
  fresh: (values: T[]) => void;
  live: (values: T[]) => void;
  fail: (message: string) => void;
  end: () => void;
  finally: (teardown: () => void) => void;
};

/**
 * What a store may say about what it holds. `local` is a complete result
 * set; `partial` is rows it holds without claiming they are all of them —
 * `partial([])` is how a store says it holds nothing.
 */
export type LocalChannel<T> = {
  partial: (values: T[]) => void;
  local: (values: T[]) => void;
};

/**
 * Write channel handed to `Remote.push` with a batch of ops.
 *
 * `set`, `removed`, `conflict` and `reject` answer one operation; `retry`
 * and `fail` apply to every operation in the push that has not been
 * answered. Answering is not settling: `conflict` leaves its operation
 * pending.
 *
 * `conflict` hands back the server's row for one operation and keeps it
 * pending, so the local change rebases through `merge` and the heartbeat
 * pushes it again. An upsert the merge leaves as it was sent is recorded as a
 * conflict instead. `reject` refuses one operation and no other: order does
 * not imply dependency. Its `kind` is `refused` unless the remote says
 * `invalid`. `retry` says nothing about the writes themselves and ends the
 * push. `fail` rejects every operation not yet answered, as `refused`; earlier
 * outcomes stand, so a server that acknowledged an operation and then rolled
 * it back has to say so through `receive`.
 *
 * `set(value)` and `conflict(value)` find their operation by `id(value)`: a
 * backend that assigns its own id leaves that operation pending forever.
 */
export type WriteChannel<T> = {
  set: (value: T) => void;
  removed: (id: string) => void;
  conflict: (value: T) => void;
  reject: (id: string, message: string, kind?: RejectionKind) => void;
  retry: () => void;
  fail: (message: string) => void;
};

/** Timing the engine owns, in milliseconds. What a store keeps, and for how
 * long, is its own business — see {@link StoreExpiry}. */
export type Expiry = {
  /** Refresh interval for observed non-live queries. Default: 30 s. */
  refresh: number;
  /**
   * How long an unobserved query stays in memory. Eviction closes its find
   * and tells the store to forget the query, but leaves stored data intact.
   * Default: 5 min.
   */
  memory: number;
};

/** What both halves must agree on. Resolved once by {@link make} from the
 * config and handed to the store: neither half defaults anything itself. */
export type Schema<T, Q> = {
  id: (value: T) => string;
  matches: (query: Q, value: T) => boolean;
  key: (query: Q) => string;
  sort: (query: Q) => (values: T[]) => T[];
  now: () => number;
};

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
export type Binding<T> = {
  item: (id: string) => T | undefined;
  changed: (values: T[]) => void;
  removed: (ids: string[]) => void;
  place: (value: T) => void;
  clear: () => void;
  remember: () => (rows: Map<string, T | undefined>) => void;
  alone?: boolean;
};

/**
 * What the engine asks of a store. One `find` per query, whatever tier
 * answers it — the engine does not know how many there are, and asks again
 * on every refresh. `forget` says the query left memory, on eviction only.
 * `tick` and `dispose` are the store's half of the heartbeat and of
 * shutdown; the engine runs its own half first and then calls them.
 */
export type Source<T, Q> = {
  online: Signal<boolean>;
  find: (query: Q, channel: ReadChannel<T> & LocalChannel<T>) => void;
  forget: (query: Q) => void;
  tick: () => void;
  dispose: () => void;
};

/**
 * A store, as {@link make} takes it: not a built store but a factory, given
 * the schema the engine resolved and a binding that already works. It hands
 * back its source in the same breath, so neither half ever exists
 * unconnected and a store may use the binding while its own constructor is
 * still running.
 *
 * `S` is whatever that store offers the application — `void` if it offers
 * nothing, {@link Store} for the one this package ships.
 */
export type StoreFactory<T, Q, S> = (schema: Schema<T, Q>, binding: Binding<T>) => [Source<T, Q>, S];

/** Remote adaptor: the authoritative store behind the network. */
export type Remote<T, Q> = {
  /**
   * App-owned connectivity signal. Update `online.value` as connectivity
   * changes; pending ops are pushed only while online.
   */
  online: Signal<boolean>;
  /** Fetch a query's complete result set. */
  fetch: (query: Q, channel: ReadChannel<T>) => void;
  /**
   * Push an ordered batch of pending ops. Each op must get an answer, or the
   * later writes of its row wait.
   */
  push: (ops: Op<T>[], channel: WriteChannel<T>) => void;
};

/**
 * A string keyspace, and the whole of what the shipped store asks of
 * persistence. Rows, query records, the outbox, rejections and kept scopes are
 * entries under a tag; what they mean is the store's business. Each kept scope
 * has a tag of its own, so the tags are not a fixed list.
 *
 * Every reply comes back through `set` — synchronously or later. Errors
 * belong to whoever implements it: a keyspace that cannot answer answers
 * with nothing.
 *
 * All `set` made in one run of code, with no `get` and no `keys` between them,
 * are kept whole or not at all. A read answers what was written before it.
 */
export type Kv = {
  /** Read the named entries under a tag, or every entry under it when
   * `keys` is `undefined`. */
  get: (tag: string, keys: string[] | undefined, set: (values: string[]) => void) => void;
  /** Reply with the key of every entry under a tag. With IndexedDB this is
   * `primaryKeys()`. */
  keys: (tag: string, set: (keys: string[]) => void) => void;
  /** Write or, with `undefined`, delete one entry. */
  set: (tag: string, key: string, value: string | undefined) => void;
  /**
   * Optional, for the store of a worker. Take the storage from the keyspace that
   * had it. From then on, write only while it is still ours: the check and the
   * writes must be one transaction. `lost` says that another keyspace took it.
   * Without `own`, a worker that the browser froze can write when it wakes, over
   * what the worker after it wrote.
   */
  own?: (lost: () => void) => void;
};

/** Timing the shipped store owns, in milliseconds. */
export type StoreExpiry = {
  /** How long an unheld query record remains in storage after that query was
   * last seen. Rows no surviving record, pending operation, rejection or kept
   * scope references are removed by the next purge. Default: 30 days. */
  local: number;
};

/** What a find may answer, for a backend that answers when asked. */
export type Answer<T> = {
  fresh: (values: T[]) => void;
  fail: (message: string) => void;
};

/**
 * What became of one write. The words are the channel's, in the past tense:
 * `saved` is `set`, `conflict` is `conflict`, `rejected` is `reject`,
 * `transient` is `retry`.
 *
 * `conflict` hands back the row the backend holds and keeps the write
 * pending, so it rebases through `merge` and goes again. A write the merge
 * leaves as it was sent is recorded as a conflict instead. `rejected` refuses
 * this one write and no other, as `refused` unless its `kind` says `invalid`. `transient` says nothing about the write at
 * all — the batch stops there, and everything unanswered goes again later.
 */
export type Outcome<T> =
  | { outcome: "saved"; value: T }
  | { outcome: "conflict"; value: T }
  | { outcome: "rejected"; message: string; kind?: RejectionKind }
  | "transient";

/** What became of one remove. Its own type, and not a variant of
 * {@link Outcome}: a shared one would let `saved` answer a remove, which
 * matches no operation and hangs it forever. */
export type Removal =
  | "removed"
  | { outcome: "rejected"; message: string; kind?: RejectionKind }
  | "transient";

/** The parts of the data that a device can keep whole. */
export type ScopeConfig<T, Q> = {
  /**
   * The scope this query asks in, if it asks in one. In a kept scope, its
   * answer is the rows of that scope that match, so each row that matches must
   * be in the scope it names.
   */
  scope: (query: Q) => string | undefined;
  /**
   * Send what changed in the scope since `stamp`, then each new change, also
   * those this device made. No stamp: the device has nothing, send `whole`.
   * Give all follows one connection: a row that moves between two scopes can
   * stay old over separate ones.
   */
  follow: (scope: string, stamp: string | undefined, channel: FollowChannel<T>) => void;
};

/** What a follow says about its scope. Callbacks on a closed follow are
 * ignored. */
export type FollowChannel<T> = {
  /** Every row of the scope, as of `stamp`. A row not listed left the scope. */
  whole: (rows: T[], stamp: string) => void;
  /** What changed since the stamp before. `removed`: ids that left the scope.
   * Without a stored stamp, the first call is `whole`. */
  changes: (rows: T[], removed: string[], stamp: string) => void;
  /** The device has all changes up to now, and the source sends each new one.
   * When nothing changed since the stamp, it is the only call. */
  live: () => void;
  /** Report a failure to the open queries of the scope. The follow stays open. */
  fail: (message: string) => void;
  /** The source stops. The next heartbeat online follows again. */
  end: () => void;
  /**
   * This device may not read the scope, or the scope does not exist. The follow
   * closes, and the store drops the scope. A session that ended is not a lost
   * scope: call `end`.
   */
  lost: () => void;
  /** Register the teardown, run once when the follow closes. */
  finally: (teardown: () => void) => void;
};

/** The scopes that this device keeps whole. */
export type Scopes = {
  /**
   * Each kept scope and what its queries may claim: `partial` while it
   * downloads, `local` when it is complete, `fresh` while it is followed.
   * Reactive, and kept through a restart. Read it in an observer: it is
   * replaced at each change.
   */
  kept: { readonly [scope: string]: Claim | undefined };
  /** Keep this scope whole on this device. */
  keep: (scope: string) => void;
  /** Stop. Its rows stay until the next purge. */
  release: (scope: string) => void;
  /**
   * Stop, and delete its rows and the answers in it now, also when it was never
   * kept. A row of another kept scope stays.
   */
  drop: (scope: string) => void;
};

/** Configuration for `Store.make`: a backend described by what it does when
 * asked. */
export type StoreConfig<T, Q> = {
  /** Answer this query with everything that matches it, or fail. */
  find: (query: Q, answer: Answer<T>) => void;
  /** Write one row and say what became of it. */
  upsert: (value: T, reply: (outcome: Outcome<T>) => void) => void;
  /** Remove one row by id and say what became of it. */
  remove: (id: string, reply: (outcome: Removal) => void) => void;
  /** Defaults to `Store.online()`. */
  online?: Signal<boolean>;
  /**
   * Where rows and bookkeeping are kept. Absent means an in-memory
   * keyspace — not a second mode, but the same code path over a dict that
   * forgets when the process does.
   */
  persist?: Kv;
  /**
   * An index of your own, for a query the store has no record of. It may
   * answer `partial` with rows it holds, and `local` only when it can
   * certify that they are the whole answer. Without it such a query is
   * answered by a scan, which never can.
   */
  lookup?: (query: Q, channel: LocalChannel<T>) => void;
  /**
   * Merge a remote value into the local value in place. Return `true` when
   * merged; `false` records the corresponding conflict and keeps the remote
   * value. Default: `Store.byMember({})`.
   */
  merge?: (change: Change<T>, remote: T) => boolean;
  expiry?: StoreExpiry;
  /** What a person can keep whole on a device. */
  scopes?: ScopeConfig<T, Q>;
};

/** Configuration for `Store.custom`: a backend described by its channels. */
export type StoreChannels<T, Q> = {
  remote: Remote<T, Q>;
  persist?: Kv;
  lookup?: (query: Q, channel: LocalChannel<T>) => void;
  merge?: (change: Change<T>, remote: T) => boolean;
  expiry?: StoreExpiry;
  /** What a person can keep whole on a device. */
  scopes?: ScopeConfig<T, Q>;
};

/**
 * Facts pushed by the remote, such as websocket deliveries. Changed values
 * join and leave matching queries. Remote values are merged with pending
 * changes and win on conflict. Deliveries do not affect query freshness.
 */
export type Receive<T> = {
  /** These values changed on the server; they replace local clean copies. */
  changed: (values: T[]) => void;
  /** These ids were deleted on the server. Ids, never full values. */
  removed: (ids: string[]) => void;
};

/**
 * Reactive write state. Read failures are returned through
 * `{noData, failed}` instead.
 */
export type Status<T> = {
  /** Number of ops waiting in the outbox. */
  pending: number;
  /**
   * Contexts for reverted conflicts and definitively rejected writes, in
   * outbox order whatever order the replies arrived in: a cascade is refused
   * cause-first, so working down the list retries the cause before the
   * consequence. At most one rejection per id, and writing to an id clears
   * the one it had. Each is kept in the keyspace until `retry` or `discard`
   * settles it, so a restart brings the list back as it was.
   */
  rejected: Rejection<T>[];
};

/** What the shipped store offers the application. {@link make} hands it back
 * beside the query object. */
export type Store<T> = {
  /**
   * Optimistically write a value, update matching in-memory queries, and
   * queue the op for remote push.
   */
  upsert: (value: T) => void;
  /** Optimistically remove a value by id and queue the op for remote push. */
  remove: (id: string) => void;
  /**
   * Make the writes of `fn` go together: the views hear them once, and the remote
   * gets them in one push. A read in `fn` sees the writes before it. If `fn`
   * throws, nothing is written and the caller gets the exception. `fn` does not
   * wait: await what it needs before. A transaction in a transaction is a part of
   * it. The remote answers each write alone, and a write that it refuses does not
   * take the others back. When the remote has not answered an older write of one
   * of the rows, the transaction and what comes after it wait for that answer.
   */
  transaction: <R>(fn: () => R extends PromiseLike<unknown> ? never : R) => void;
  /** Inbound push from server subscriptions. */
  receive: Receive<T>;
  /** Reactive sync state (tilia object). */
  status: Status<T>;
  /**
   * Queue the refused work again and drop the rejection. The edit is
   * re-applied as an ordinary optimistic write, so its change is computed
   * against the value that stands now rather than the one it was refused
   * against. The work is queued as a copy, so the record stays history even
   * once the row it describes is back in play. Acts only on the exact record
   * it is handed: a rejection already replaced or cleared is a no-op. An
   * `invalid` rejection fails each time: `retry` keeps it and sends nothing,
   * and only `discard` settles it.
   */
  retry: (rejection: Rejection<T>) => void;
  /** Drop a rejection without retrying it. Same exact-record rule as
   * `retry`. */
  discard: (rejection: Rejection<T>) => void;
  /**
   * Absent when the store runs in the page: only a store that is alone with its
   * storage can keep a scope.
   */
  scopes?: Scopes;
  /**
   * Delete everything: rows, records, kept scopes, rejections, and the writes
   * that wait.
   * Resolves when storage is empty, rejects when it can still hold something.
   * Warn the person on `status.pending` first.
   */
  clear: () => Promise<void>;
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
  _alone: (known: (era: string) => void, lost?: () => void) =>
    | {
        scopes?: Scopes;
        stop: () => Promise<void>;
        settled: () => Promise<void>;
        safe: () => Promise<boolean>;
        late: (ids: string[], write: (stored: (T | undefined)[]) => void) => Promise<void>;
      }
    | undefined;
};

/** Debug view: which query keys are observed (live) vs cached (idle). */
export type Canopy = {
  live: string[];
  idle: string[];
};

/** Configuration for {@link make}. Everything here is the engine's; what
 * belongs to a store is in the value you give `store`. */
export type Config<T, Q, S> = {
  /** Return a unique id for a given value. */
  id: (value: T) => string;
  /**
   * Return true if a value belongs to a query. Queries must be expressible
   * as pure predicates over one row, and a find must answer with the complete
   * result set: limits, pagination and aggregates do not fit this shape.
   */
  matches: (query: Q, value: T) => boolean;
  /** Where answers come from and where writes go. `Store.custom` and
   * `Store.make` are the ones this package ships; any factory of this shape
   * will do. */
  store: StoreFactory<T, Q, S>;
  expiry?: Expiry;
  now?: () => number;
  key?: (query: Q) => string;
  /** Return a sorter for a query. */
  sort?: (query: Q) => (values: T[]) => T[];
  /**
   * A find failed and the read site will not be told, because it still has
   * something to show. Refresh failures land here; a first failure, with
   * nothing behind it, reaches the read site as `{noData, failed}` instead.
   */
  onError?: (query: Q, message: string) => void;
};

export type TiliaQuery<T, Q> = {
  /** Read the first result of a query (first per `sort`). Answers
   * `{noData, noMatch}` when the result set is empty. Reactive. */
  one: (query: Q) => Loadable<T>;
  /** Read a query's results. Reactive. */
  array: (query: Q) => Loadable<T[]>;
  /**
   * Time heartbeat, for both halves: refresh, expiry, gc, local purge and
   * push retries all happen here. The engine owns no timers. Call it at
   * least twice per refresh interval.
   */
  tick: () => void;
  /**
   * Stop watching connectivity, close every open find — each registered
   * `finally` teardown runs — and then dispose the store. Cached data is
   * left to normal expiry and nothing is written on the way out. Safe to
   * call more than once.
   */
  dispose: () => void;
  /** Internal/debug: observed vs idle query keys. */
  _canopy: () => Canopy;
};

/**
 * The store this package ships: a write-through cache with an outbox, a
 * three-way merge, a query registry and local expiry. It is one value the
 * `store` field can take, not a second entry point.
 */
export declare const Store: {
  /** A keyspace that forgets when the process does. What `persist` defaults
   * to, and the only one this package ships — IndexedDB lives behind
   * `@tilia/query/indexeddb`. */
  memory(): Kv;
  /** The tag rows are kept under: one entry per row, keyed by its id,
   * holding the value as JSON. Documented because whoever writes the
   * keyspace is who can index it — and `lookup` is theirs to write too. */
  rowTag: string;
  /**
   * Connectivity, once per process. Where there is no `addEventListener`
   * there is nothing to listen to, and a process that cannot be told it is
   * offline is treated as online.
   */
  online(): Signal<boolean>;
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
   *
   * `ignore` names members the remote owns: they always take the remote value
   * and never conflict.
   */
  byMember<T>(config: { ignore?: (keyof T & string)[] }): (change: Change<T>, remote: T) => boolean;
  /**
   * A store described by what its backend does when asked. Operations are
   * issued one at a time, each waiting for its outcome: that is what lets a
   * batch stop at the first `transient` with nothing further sent, and it
   * keeps a cascade in the order the outbox holds it.
   */
  make<T, Q>(config: StoreConfig<T, Q>): StoreFactory<T, Q, Store<T>>;
  /**
   * A store described by its channels: an adaptor that answers a find when
   * it can, pushes a batch when asked, and may push facts in at any time.
   * Anything that pushes uses this one.
   */
  custom<T, Q>(channels: StoreChannels<T, Q>): StoreFactory<T, Q, Store<T>>;
};

/**
 * Deterministic JSON serialization (sorted keys); the default `key`.
 * Only meaningful on plain data — no functions, no cycles.
 */
export function sortedStringify(value: unknown): string;

/**
 * Build the query object, and whatever the store offers beside it.
 *
 * Values and queries are held in plain JavaScript objects and absence is
 * read as `undefined`, so a value or a query must never be `null` or
 * `undefined` itself.
 *
 * The store this package ships asks two more things of a value, and another
 * store may not: that it survive a JSON round trip unchanged — no functions,
 * no cycles, no class instances, nothing whose identity carries meaning —
 * and that the backend preserve the id the client sent.
 */
export function make<T, Q, S>(config: Config<T, Q, S>): [TiliaQuery<T, Q>, S];
