// B+C · the store this package ships: a write-through cache with an outbox.
// It owns optimistic writes, the three-way merge, rejections, durable rows,
// the query registry and local expiry, and it answers the engine's finds from
// local storage first and the remote after. Another store — a database that
// keeps itself in sync — replaces the whole of it, which is why the engine
// never reaches past `source`.

// `Dict` and `Arr` are the shadowing bindings the whole package reads
// through; the shadow is the point.
@@warning("-44")
open TiliaQuerySchema

open TiliaQueryEngine

@tag("op")
type op<'a> =
  | @as("upsert") Upsert({value: 'a, base?: 'a})
  | @as("remove") Remove({id: string, base?: 'a})

@tag("change")
type change<'a> =
  | @as("clean") Clean({value: 'a})
  | @as("created") Created({edited: 'a})
  | @as("updated") Updated({base: 'a, edited: 'a})
  | @as("removed") Removed({base: 'a})

@tag("rejection")
type rejection<'a> =
  | @as("createConflict") CreateConflict({edited: 'a, remote?: 'a})
  | @as("createFailed") CreateFailed({edited: 'a, message: string, kind: kind})
  | @as("updateConflict") UpdateConflict({base: 'a, edited: 'a, remote?: 'a})
  | @as("updateFailed") UpdateFailed({base: 'a, edited: 'a, message: string, kind: kind})
  | @as("removeConflict") RemoveConflict({base: 'a, remote?: 'a})
  | @as("removeFailed") RemoveFailed({base: 'a, message: string, kind: kind})

type status<'a> = {
  pending: int,
  rejected: array<rejection<'a>>,
}

type receive<'a> = {
  changed: array<'a> => unit,
  removed: array<string> => unit,
}

type remote<'query, 'a> = {
  online: Tilia.signal<bool>,
  fetch: ('query, Channel.read<'a>) => unit,
  push: (array<op<'a>>, Channel.write<'a>) => unit,
}

/**
 * A string keyspace, and the whole of what this store asks of persistence.
 * Rows, query records, the outbox and rejections are entries under a tag:
 * what they mean is the store's business, and a keyspace never has to know.
 *
 * Every reply comes back through `set` — synchronously or later, like
 * everything else here. Errors belong to whoever implements it: a keyspace
 * that cannot answer answers with nothing.
 *
 * All `set` made in one run of code, with no `get` and no `keys` between them,
 * are kept whole or not at all. A read answers what was written before it.
 */
/**
 * The tag rows are kept under. One entry per row, keyed by its id, holding
 * the value as JSON — documented because whoever writes the keyspace is who
 * can index it, and `lookup` is theirs to write too.
 */
let rowTag = "row"

module Kv = {
  type t = {
    /** Read the named entries under a tag, or every entry under it when
     `keys` is omitted. */
    get: (~tag: string, ~keys: array<string>=?, ~set: array<string> => unit) => unit,
    /** Reply with the key of every entry under a tag. Cheaper than reading
     them: with IndexedDB this is `primaryKeys()`. */
    keys: (~tag: string, ~set: array<string> => unit) => unit,
    /** Write or, with `None`, delete one entry. */
    set: (~tag: string, ~key: string, option<string>) => unit,
    /**
     * Optional, for the store of a worker. Take the storage from the keyspace that
     * had it. From then on, write only while it is still ours: the check and the
     * writes must be one transaction. `lost` says that another keyspace took it.
     * Without `own`, a worker that the browser froze can write when it wakes, over
     * what the worker after it wrote.
     */
    own?: (unit => unit) => unit,
  }

  /**
   * The default. Absent persistence is not a second mode — it is a keyspace
   * that forgets when the process does, and it costs a dict.
   */
  let make = (): t => {
    let tags: dict<dict<string>> = Dict.make()
    let tagged = tag =>
      switch tags->Dict.get(tag) {
      | Value(entries) => entries
      | Null | Undefined =>
        let entries = Dict.make()
        tags->Dict.set(tag, entries)
        entries
      }
    {
      get: (~tag, ~keys=?, ~set) => {
        let entries = tagged(tag)
        set(
          switch keys {
          | Some(keys) =>
            keys->Array.filterMap(key =>
              switch entries->Dict.get(key) {
              | Value(value) => Some(value)
              | Null | Undefined => None
              }
            )
          | None => entries->Dict.values
          },
        )
      },
      keys: (~tag, ~set) => set(tagged(tag)->Dict.keys),
      set: (~tag, ~key, value) =>
        switch value {
        | Some(value) => tagged(tag)->Dict.set(key, value)
        | None => tagged(tag)->Dict.delete(key)
        },
    }
  }
}

/** Timing this store owns, in milliseconds: how long a row nothing
 references is kept in local storage. */
type expiry = {local: float}

// === Mutations (outbox)

/** A queued write, ordered by `seq` and guarded from duplicate pushes by `flight`. */
type outboxOp<'a> = {
  seq: float,
  mutable op: op<'a>,
  mutable change: option<change<'a>>,
  mutable flight: bool,
  /** The row left the device since, with its scope or by a `drop`: an answer
   about this write does not bring it back. */
  mutable overtaken: bool,
  /** For a remove: the row as the remote said it since. A refusal shows this one.
   `base` stays what the person removed: an undo starts from it. */
  mutable remote?: 'a,
  /** For an edit: the row as it was sent last. The app can edit it in place. */
  mutable sent?: 'a,
  /** What the person did while this write was in flight. It waits for the answer. */
  mutable next?: op<'a>,
  /** The transaction that this write goes with, until it is sent. */
  mutable group?: float,
}

let copy: outboxOp<'a> => outboxOp<'a> = %raw(`
function copy(entry) {
  return {...entry};
}`)

/** The entry as it was, with the same identity: a push on its way knows it. */
let putBack: (outboxOp<'a>, outboxOp<'a>) => unit = %raw(`
function putBack(entry, saved) {
  for (const name of Object.keys(entry)) delete entry[name];
  Object.assign(entry, saved);
}`)

/** The persisted form drops what is only true in flight. */
let encodeOp: outboxOp<'a> => string = %raw(`
function encodeOp(entry) {
  const overtaken = entry.overtaken || undefined;
  const {seq, op, change, remote, next, group} = entry;
  return JSON.stringify({seq, op, change, overtaken, remote, next, group});
}`)

/** Returns Undefined on malformed kv data: the entry is skipped, not fatal. */
let parseOp: string => nullable<outboxOp<'a>> = %raw(`
function parseOp(value) {
  try {
    const r = JSON.parse(value);
    if (
      r &&
      typeof r.seq === "number" &&
      r.op &&
      (r.op.op === "upsert" || r.op.op === "remove") &&
      (r.change ? typeof r.change.change === "string" : r.op.op === "remove")
    ) {
      const overtaken = r.overtaken === true;
      const {seq, op, change, remote, next, group} = r;
      return {seq, op, change, flight: false, overtaken, remote, next, group};
    }
  } catch (_) {}
  return undefined;
}`)

/**
 * Deep copy through the store contract: values are already required to
 * survive a JSON round trip, so nothing new is asked of them here.
 */
let snapshot: 'a => 'a = %raw(`
function snapshot(value) {
  return JSON.parse(JSON.stringify(value));
}`)

/** A rejection kept with the seq of the write it refused, so boot can put
 it back in its place. */
type rejectionEntry<'a> = {seq: float, rejection: rejection<'a>}

@scope("JSON") @val external encodeRejection: rejectionEntry<'a> => string = "stringify"

/** Returns Undefined on malformed kv data: the entry is skipped, not fatal. */
let parseRejection: string => nullable<rejectionEntry<'a>> = %raw(`
function parseRejection(value) {
  try {
    const r = JSON.parse(value);
    if (r && typeof r.seq === "number" && r.rejection && typeof r.rejection.rejection === "string") {
      // Written before kinds existed, when every failure was a refusal.
      if (r.rejection.rejection.endsWith("Failed") && r.rejection.kind === undefined) {
        r.rejection.kind = "refused";
      }
      return r;
    }
  } catch (_) {}
  return undefined;
}`)

// === Query records (registry)

/** Rows go through the same round trip the whole store contract rests on. */
@scope("JSON") @val external encodeRow: 'a => string = "stringify"

/** Returns Undefined on malformed kv data: the row is skipped, not fatal. */
let parseRow: string => nullable<'a> = %raw(`
function parseRow(value) {
  try {
    const r = JSON.parse(value);
    if (r && typeof r === "object") return r;
  } catch (_) {}
  return undefined;
}`)

/** Durable query result used to find rows still reachable during local purge. */
type queryRecord<'query> = {
  key: string,
  // The query itself, so matches can run on disk-only records. Undefined on synthetics.
  query: nullable<'query>,
  mutable ids: array<string>,
  mutable lastSeen: float,
}

@scope("JSON") @val external encodeRecord: queryRecord<'query> => string = "stringify"

/** Returns Undefined on malformed kv data: the entry is skipped, not fatal. */
let parseRecord: string => nullable<queryRecord<'query>> = %raw(`
function parseRecord(value) {
  try {
    const r = JSON.parse(value);
    if (r && typeof r.key === "string" && Array.isArray(r.ids) && typeof r.lastSeen === "number") {
      return r;
    }
  } catch (_) {}
  return undefined;
}`)

// === Kept scopes

/** The parts of the data that a device can keep whole. */
type scopeConfig<'query, 'a> = {
  scope: 'query => option<string>,
  follow: (string, ~stamp: option<string>, Channel.follow<'a>) => unit,
}

type scopes = {
  kept: dict<claim>,
  keep: string => unit,
  release: string => unit,
  drop: string => unit,
}

/** What a store that is alone with its storage gives to the worker it runs in. */
type alone<'a> = {
  scopes?: scopes,
  /** End what runs, then write nothing more: another worker takes the storage. */
  stop: unit => promise<unit>,
  /** Every `keep`, `release` and `drop` asked before is stored. */
  settled: unit => promise<unit>,
  /** Resolves when all that was written before is stored. `false`: another worker
   took the storage, and nothing was written since. */
  safe: unit => promise<bool>,
  /** Write to rows that are not in memory. `write` gets the stored rows. If there
   is none, the row left the device, and the write does not bring it back. */
  late: (array<string>, array<option<'a>> => unit) => promise<unit>,
}

/** `Stalled` after a batch that storage lost: to follow again at once would
 download the scope at each heartbeat. */
type following = Idle | Stalled | Open({mutable live: bool, close: unit => unit})

/** A kept scope. With no stamp, the device does not have all of it. */
type keep = {
  scope: string,
  mutable stamp: option<string>,
  mutable ids: Set.t<string>,
  mutable following: following,
}

type keepEntry = {scope: string, stamp?: string}

// The app gets back the very value that it threw: a `catch` of ReScript wraps it.
type thrown
let attempt: (unit => unit) => option<thrown> = %raw(`
function attempt(job) {
  try { job(); } catch (error) { return {error}; }
}`)
let rethrow: option<thrown> => unit = %raw(`
function rethrow(thrown) {
  if (thrown) throw thrown.error;
}`)

/** One `set` that waits for the end of a transaction. `own`: it comes from a write
 of the transaction, which an exception takes back. */
type waitingSet = {tag: string, key: string, value: option<string>, own: bool}

/** The transaction that runs. */
type transaction<'a> = {
  group: float,
  sets: Map.t<string, waitingSet>,
  /** Each row that it wrote, as it was in memory before. */
  rows: Map.t<string, option<'a>>,
}

@scope("JSON") @val external encodeKeep: keepEntry => string = "stringify"

/** Returns Undefined on malformed kv data: the entry is skipped, not fatal. */
let parseKeep: string => nullable<keepEntry> = %raw(`
function parseKeep(value) {
  try {
    const r = JSON.parse(value);
    if (r && typeof r.scope === "string") return r;
  } catch (_) {}
  return undefined;
}`)

/** A query the engine holds in memory, with the channel of its last find. */
type held<'query, 'a> = {
  query: 'query,
  scope: option<string>,
  channel: Channel.find<'a>,
}

/**
 * What a find may answer, for a backend that answers when asked. `fresh` is
 * the complete result set as of now; `fail` is a message. The weaker claims
 * are not here: what the store holds is the store's own business.
 */
type answer<'a> = {
  fresh: array<'a> => unit,
  fail: string => unit,
}

/**
 * What became of one write. The words are the channel's, in the past tense:
 * `Saved` is `set`, `Conflict` is `conflict`, `Rejected` is `reject`,
 * `Transient` is `retry`.
 *
 * `Conflict` hands back the row the backend holds and keeps the write
 * pending, so it rebases through `merge` and goes again. A write the merge
 * leaves as it was sent is recorded as a conflict instead. `Rejected` refuses
 * this one write and no other, as `Refused` unless its `kind` says `Invalid`.
 * `Transient` says nothing about the write at
 * all — the batch stops there, and everything unanswered goes again later.
 */
module Outcome = {
  @tag("outcome")
  type t<'a> =
    | @as("saved") Saved({value: 'a})
    | @as("conflict") Conflict({value: 'a})
    | @as("rejected") Rejected({message: string, kind?: kind})
    | @as("transient") Transient
}

/**
 * What became of one remove. Its own type, and not a variant of `Outcome`:
 * a shared one would let `Saved` answer a remove, which matches no operation
 * and hangs it forever. Its own module too, so both can keep the words they
 * share.
 */
module Removal = {
  @tag("outcome")
  type t =
    | @as("removed") Removed
    | @as("rejected") Rejected({message: string, kind?: kind})
    | @as("transient") Transient
}

/** What `byMember` leaves to the remote. */
type byMember = {ignore?: array<string>}

external members: 'a => dict<JSON.t> = "%identity"

let sameMember = (a, b, name) =>
  sortedStringify(members(a)->Dict.get(name)) === sortedStringify(members(b)->Dict.get(name))

/** Every member name of these rows. */
let memberNames = rows => rows->Array.flatMap(row => members(row)->Dict.keys)

/** Write the members named, as `theirs` has them, into `mine`. */
let takeMembers = (mine, theirs, names) =>
  names->Array.forEach(name =>
    if !sameMember(mine, theirs, name) {
      switch members(theirs)->Dict.get(name) {
      | Value(value) => members(mine)->Dict.set(name, value)
      | Null => members(mine)->Dict.set(name, JSON.Null)
      | Undefined => members(mine)->Dict.delete(name)
      }
    }
  )

/**
 * The three-way merge, member by member, and what `merge` defaults to. A
 * member the person did not edit takes the remote value; an edit stands while
 * the remote did not change the same member.
 */
let byMember = ({?ignore}: byMember) => {
  let ignore = switch ignore {
  | Some(ignore) => ignore
  | None => []
  }
  (~change: change<'a>, ~remote: 'a) =>
    switch change {
    | Clean(_) => false
    | Removed(_) => true
    | Created({edited}) =>
      takeMembers(edited, remote, ignore)
      true
    // Edited in place: what the row was is gone, and every member would pass
    // for one the person left alone.
    | Updated({base, edited}) if base === edited => false
    | Updated({base, edited}) =>
      let names = memberNames([base, edited, remote])
      let untouched = name => ignore->Array.includes(name) || sameMember(base, edited, name)
      // Every member is checked before one is written: a merge that declines
      // must leave the edit as the person made it.
      let conflict =
        names->Array.some(name =>
          !untouched(name) && !sameMember(base, remote, name) && !sameMember(edited, remote, name)
        )
      if !conflict {
        takeMembers(edited, remote, names->Array.filter(untouched))
      }
      !conflict
    }
}

/** Configuration for `connect`. */
type config<'query, 'a> = {
  schema: schema<'query, 'a>,
  expiry: expiry,
  remote: remote<'query, 'a>,
  persist: Kv.t,
  lookup?: ('query, Channel.local<'a>) => unit,
  merge?: (~change: change<'a>, ~remote: 'a) => bool,
  scopes?: scopeConfig<'query, 'a>,
}

/** What this store offers the application. The heartbeat and shutdown are
 not here: they reach the store through its source, so whoever holds the
 query object drives one clock and closes one thing. */
type t<'a> = {
  upsert: 'a => unit,
  remove: string => unit,
  transaction: (unit => unit) => unit,
  receive: receive<'a>,
  status: status<'a>,
  retry: rejection<'a> => unit,
  discard: rejection<'a> => unit,
  scopes?: scopes,
  clear: unit => promise<unit>,
  _alone: (string => unit, ~lost: unit => unit=?) => option<alone<'a>>,
}

/** Build the store around a binding that already works, and hand back the
 source the engine will read from. The outbox replay belongs here, in the
 store's own construction. */
/**
 * Connectivity, once per process. Where there is no `addEventListener` there
 * is nothing to listen to, and a process that cannot be told it is offline
 * is treated as online — the alternative is an application that never pushes.
 */
let online: unit => Tilia.signal<bool> = {
  let listen: (unit => unit) => bool = %raw(`
function listen(fn) {
  if (typeof addEventListener !== "function") return false;
  addEventListener("online", fn);
  addEventListener("offline", fn);
  return true;
}`)
  let reachable: unit => bool = %raw(`
function reachable() {
  return typeof navigator === "object" && navigator && typeof navigator.onLine === "boolean"
    ? navigator.onLine
    : true;
}`)
  let shared = ref(None)
  () =>
    switch shared.contents {
    | Some(signal) => signal
    | None =>
      let (signal, set) = Tilia.signal(reachable())
      listen(() => set(reachable()))->ignore
      shared := Some(signal)
      signal
    }
}

/**
 * A remote built from three functions instead of two channels: the batching,
 * the ordering and the protocol are this package's, and the application is
 * left with a translation table.
 *
 * Operations are issued one at a time, each waiting for its outcome, which is
 * what lets the batch stop at the first `Transient` with nothing further
 * sent — and keeps a cascade in the order the outbox holds it.
 */
let asRemote = (
  ~id: 'a => string,
  ~online: Tilia.signal<bool>,
  ~find: ('query, answer<'a>) => unit,
  ~upsert: ('a, Outcome.t<'a> => unit) => unit,
  ~remove: (string, Removal.t => unit) => unit,
): remote<'query, 'a> => {
  online,
  fetch: (query, channel) => find(query, {fresh: channel.fresh, fail: channel.fail}),
  push: (ops, channel) => {
    // One reply per operation: a second one has nothing left to answer, and
    // acting on it would issue the rest of the batch twice.
    let once = reply => {
      let answered = ref(false)
      outcome =>
        if !answered.contents {
          answered := true
          // A view that throws must not stop the operations after this one.
          Tilia.batch(() => reply(outcome))
        }
    }
    let rec next = index =>
      switch ops->Arr.at(index) {
      | Null | Undefined => ()
      | Value(Upsert({value})) =>
        upsert(
          value,
          once(outcome =>
            switch outcome {
            | Outcome.Saved({value}) =>
              channel.set(value)
              next(index + 1)
            | Conflict({value}) =>
              channel.conflict(value)
              next(index + 1)
            | Rejected({message, ?kind}) =>
              channel.reject(id(value), message, ~kind?)
              next(index + 1)
            | Transient => channel.retry()
            }
          ),
        )
      | Value(Remove({id: rid})) =>
        remove(
          rid,
          once(outcome =>
            switch outcome {
            | Removal.Removed =>
              channel.removed(rid)
              next(index + 1)
            | Rejected({message, ?kind}) =>
              channel.reject(rid, message, ~kind?)
              next(index + 1)
            | Transient => channel.retry()
            }
          ),
        )
      }
    next(0)
  },
}

let connect = (
  {schema, expiry, remote, persist: storage, ?lookup, ?merge, ?scopes}: config<'query, 'a>,
  binding: binding<'a>,
) => {
  let {id, matches, key, now, _} = schema
  let merge = switch merge {
  | Some(merge) => merge
  | None => byMember({})
  }

  // New at each `clear`: what was asked in another era has no answer left.
  let era = ref("")
  // The time of the last `clear`, later than the one before when the clock went
  // back. It makes the era, so that a worker can tell which of two came last.
  let cleared = ref(0.0)
  let current = () => {
    let asked = era.contents
    () => era.contents === asked
  }
  // How many `clear` still read what they have to delete. They delete what is
  // written meanwhile too, so it is not written at all.
  let clearing = ref(0)
  // Another worker has the storage.
  let stopped = ref(false)
  // The store of a worker takes the storage before it reads anything: what another
  // worker writes after that is refused.
  let robbed = ref(false)
  let onRobbed = ref(() => ())
  if binding.alone === Some(true) {
    storage.own->Option.forEach(own =>
      own(() => {
        robbed := true
        stopped := true
        onRobbed.contents()
      })
    )
  }
  let guard = set => {
    let valid = current()
    values =>
      if valid() {
        set(values)
      }
  }
  let running: ref<option<transaction<'a>>> = ref(None)
  let writing = ref(false)
  // What `job` stores belongs to the transaction that runs.
  let asWrite = job => {
    let before = writing.contents
    writing := true
    let thrown = attempt(job)
    writing := before
    rethrow(thrown)
  }
  let persist: Kv.t = {
    get: (~tag, ~keys=?, ~set) => storage.get(~tag, ~keys?, ~set=guard(set)),
    keys: (~tag, ~set) => storage.keys(~tag, ~set=guard(set)),
    set: (~tag, ~key, value) =>
      if clearing.contents === 0 && !stopped.contents {
        let name = `${tag} ${key}`
        switch running.contents {
        | Some({sets}) if writing.contents || sets->Map.has(name) =>
          sets->Map.set(name, {tag, key, value, own: writing.contents})
        | _ => storage.set(~tag, ~key, value)
        }
      },
  }

  // After a `clear`, this never resolves: the job that waits for it is over.
  let read = (~tag, ~keys=?) =>
    Promise.make((resolve, _) => persist.get(~tag, ~keys?, ~set=values => resolve(values)))
  let readKeys = tag => Promise.make((resolve, _) => persist.keys(~tag, ~set=keys => resolve(keys)))

  let keepTag = "keep"
  let memberTag = scope => "in:" ++ scope
  let index: dict<keep> = Dict.make()
  let owned = rid => index->Dict.values->Array.some(({ids}) => ids->Set.has(rid))
  let completed = scope =>
    switch scope {
    | Some(scope) =>
      switch index->Dict.get(scope) {
      | Value({stamp: Some(_)} as keep) => Some(keep)
      | Value(_) | Null | Undefined => None
      }
    | None => None
    }

  let claimOf = ({stamp, following}: keep) =>
    switch (stamp, following) {
    | (None, _) => Partial
    | (Some(_), Open({live: true})) => Fresh
    | (Some(_), _) => Local
    }
  let (kept, setKept) = Tilia.signal(Dict.make()->Tilia.tilia)
  // A claim changes in place.
  let tell = (keep: keep) =>
    if index->Dict.get(keep.scope) === Value(keep) {
      kept.value->Dict.set(keep.scope, claimOf(keep))
    }
  // The list is replaced, one time for the jobs that run together: a reader of
  // its keys does not hear one that is deleted.
  let listed = ref(true)
  let publish = () =>
    if !listed.contents {
      listed := true
      let claims = Dict.make()
      index->Dict.forEach(keep => claims->Dict.set(keep.scope, claimOf(keep)))
      setKept(claims->Tilia.tilia)
    }

  // One job at a time: an answer read from a scope cannot miss a batch, and a
  // batch cannot hide that the one before it was lost.
  let last = ref(Promise.resolve())
  let queue = job => {
    let done = last.contents->Promise.then(job)
    // An error of the app does not stop the jobs after it. The promise of
    // `finally` has no handler, so the app sees it.
    let settled = done->Promise.catch(_ => Promise.resolve())
    last := settled
    done
    ->Promise.finally(() =>
      if last.contents === settled {
        publish()
      }
    )
    ->ignore
  }

  // A batch waits for storage. What another source says after it must not go
  // before it: an old row would stay in a list that no source tells again.
  let inTurn = job =>
    if scopes === None {
      Tilia.batch(job)
    } else {
      let valid = current()
      queue(async () =>
        if valid() {
          Tilia.batch(job)
        }
      )
    }

  // Rows live in the keyspace beside the bookkeeping. Nothing is optional
  // here any more: a store with no persistence configured has a keyspace
  // that forgets when the process does, which is the same code path.
  let rowTag = rowTag
  let putRow = value => persist.set(~tag=rowTag, ~key=id(value), Some(encodeRow(value)))
  // For a row of a kept scope, storage has only what the remote said.
  let dropRow = rid =>
    if !owned(rid) {
      persist.set(~tag=rowTag, ~key=rid, None)
    }
  // A row still live in the engine answers as the live object, never as its
  // JSON copy: a kept reference must survive a local answer.
  let decodeRows = values =>
    values->Array.filterMap(value =>
      switch parseRow(value) {
      | Value(row) =>
        switch binding.item(id(row)) {
        | Some(live) => Some(live)
        | None => Some(row)
        }
      | Null | Undefined => None
      }
    )

  // The write-through registry wins over older persisted records during purge.
  let queryTag = "query"
  let syntheticPrefix = "__id:"
  let registry: dict<queryRecord<'query>> = Dict.make()
  let persistRecord = (record: queryRecord<'query>) =>
    persist.set(~tag=queryTag, ~key=record.key, Some(encodeRecord(record)))
  // The queries the engine holds in memory, and when each was last asked
  // for. A query is held from its first find until `forget`, which is the
  // store's only view of what is still on screen: the registry is maintained
  // for these, and their records are never purged.
  let held: dict<held<'query, 'a>> = Dict.make()
  let asking = scope => held->Dict.values->Array.filter(asked => asked.scope === Some(scope))
  let lastFindAt: dict<float> = Dict.make()
  // The strongest claim a held query has been recorded from. The engine
  // refuses a weakened answer and so does the record behind it: local
  // storage answering a refresh must not put back what the remote dropped.
  let recorded: dict<claim> = Dict.make()
  let findAt = k =>
    switch lastFindAt->Dict.get(k) {
    | Value(t) => t
    | Null | Undefined => 0.0
    }

  // A late delivery must not extend the retention of an unobserved query, so
  // a record is dated by the find that asked for it, never by the answer.
  let recordSeen = (k, query, claim, ids) => {
    let weaker = switch recorded->Dict.get(k) {
    | Value(current) => rank(claim) < rank(current)
    | Null | Undefined => false
    }
    if weaker {
      ()
    } else {
      recorded->Dict.set(k, claim)
      let record = switch registry->Dict.get(k) {
      | Value(record) => record
      | Null | Undefined =>
        let record = {key: k, query: Value(query), ids: [], lastSeen: 0.0}
        registry->Dict.set(k, record)
        record
      }
      record.lastSeen = Math.max(record.lastSeen, findAt(k))
      record.ids = ids
      persistRecord(record)
    }
  }

  // B · which query records list this row. Only records for held queries are
  // maintained here; a record for a query that left memory is repaired by the
  // purge instead.
  let join = values =>
    held->Dict.forEachWithKey(({query}, k) =>
      switch registry->Dict.get(k) {
      | Value(record) =>
        // Do not mutate in place: the value may be shared.
        relist(record.ids, values, id, matches(query, _))->Option.forEach(ids => {
          record.ids = ids
          persistRecord(record)
        })
      | Null | Undefined => ()
      }
    )

  // The same, and whether any record lists it: the answer decides whether
  // local storage keeps a copy.
  let joinRegistry = value => {
    join([value])
    registry->Dict.values->Array.some(record => record.ids->Array.includes(id(value)))
  }

  // Track queued writes in order and persist them for restart recovery.
  let (pending_, setPending) = Tilia.signal(0)
  let status: status<'a> = Tilia.tilia({pending: Tilia.lift(pending_), rejected: []})
  let outboxTag = "outbox"
  let eraTag = "era"
  let outbox: array<outboxOp<'a>> = []
  let nextSeq = ref(0.0)
  let syncPending = () => setPending(outbox->Array.length)

  let opId = (op: op<'a>) =>
    switch op {
    | Upsert({value}) => id(value)
    | Remove({id}) => id
    }

  let rejectionId = rejection =>
    switch rejection {
    | CreateConflict({edited: record})
    | CreateFailed({edited: record})
    | UpdateConflict({edited: record})
    | UpdateFailed({edited: record})
    | RemoveConflict({base: record})
    | RemoveFailed({base: record}) =>
      id(record)
    }

  // The operation each rejection stands for, so the list can be ordered by
  // it rather than by the order replies happen to arrive in. Private: the
  // seq is bookkeeping, not something an app should read off a rejection.
  let rejectionSeq: dict<float> = Dict.make()
  let rejectionTag = "rejection"
  let seqOf = rejection =>
    switch rejectionSeq->Dict.get(rejectionId(rejection)) {
    | Value(seq) => seq
    | Null | Undefined => 0.0
    }

  let insertRejection = (~seq, rejection) => {
    rejectionSeq->Dict.set(rejectionId(rejection), seq)
    switch status.rejected->Array.findIndex(value => seqOf(value) > seq) {
    | -1 => status.rejected->Array.push(rejection)
    // One change for a view: between two moves, the list holds a row twice.
    | i =>
      Tilia.batch(() => status.rejected->Array.splice(~start=i, ~remove=0, ~insert=[rejection]))
    }
  }

  let addRejection = (~seq, rejection) => {
    let rid = rejectionId(rejection)
    // The single boundary where a live change becomes a historical record:
    // copy it here, so no later branch can hand out a value still in play.
    let rejection = snapshot(rejection)
    switch status.rejected->Array.findIndex(value => rejectionId(value) === rid) {
    | -1 => insertRejection(~seq, rejection)
    // A replacement keeps the place its id already holds: the list orders the
    // work that was refused, and that work queued once.
    | i => status.rejected->Array.set(i, rejection)
    }
    persist.set(
      ~tag=rejectionTag,
      ~key=rid,
      Some(encodeRejection({seq: seqOf(rejection), rejection})),
    )
  }

  let dropRejection = rid =>
    switch status.rejected->Array.findIndex(value => rejectionId(value) === rid) {
    | -1 => false
    | i =>
      Tilia.batch(() => status.rejected->Array.splice(~start=i, ~remove=1, ~insert=[]))
      rejectionSeq->Dict.delete(rid)
      asWrite(() => persist.set(~tag=rejectionTag, ~key=rid, None))
      true
    }

  let persistOp = (entry: outboxOp<'a>) =>
    persist.set(~tag=outboxTag, ~key=Float.toString(entry.seq), Some(encodeOp(entry)))

  let confirmed = (entry: outboxOp<'a>) => {
    let i = outbox->Array.indexOf(entry)
    if i >= 0 {
      outbox->Array.splice(~start=i, ~remove=1, ~insert=[])
    }
    persist.set(~tag=outboxTag, ~key=Float.toString(entry.seq), None)
    syncPending()
  }

  let pending = rid => outbox->Array.find(entry => opId(entry.op) === rid)

  // The last thing that the person did to the row.
  let latest = (entry: outboxOp<'a>) => entry.next->Option.getOr(entry.op)

  // The change of a row once the person did `op` over an earlier `change`.
  let over = (change, op) =>
    switch (op, change) {
    | (Upsert({value}), Some(Updated({base}) | Removed({base}) | Clean({value: base}))) =>
      Some(Updated({base, edited: value}))
    | (Upsert({value}), Some(Created(_)) | None) => Some(Created({edited: value}))
    | (Remove(_), Some(Updated({base}) | Removed({base}) | Clean({value: base}))) =>
      Some(Removed({base: base}))
    | (Remove(_), Some(Created(_)) | None) => None
    }

  // The write that waits takes its turn, over what came of the one before it.
  let advance = (entry, change) => {
    let op = latest(entry)
    entry.change = over(change, op)
    entry.op = op
    entry.next = None
    entry.remote = None
    entry.flight = false
    persistOp(entry)
  }

  let applyPending = (query, values) => {
    let apply = (values, op) =>
      switch op {
      | Upsert({value}) =>
        let vid = id(value)
        if !matches(query, value) {
          // A pending move keeps the row out of queries it left.
          values->Array.filter(v => id(v) !== vid)
        } else if values->Array.some(v => id(v) === vid) {
          values->Array.map(v => id(v) === vid ? value : v)
        } else {
          values->Array.concat([value])
        }
      | Remove({id: rid}) => values->Array.filter(v => id(v) !== rid)
      }
    outbox->Arr.reduce((values, entry) =>
      // The row left the device: a write that waits does not bring it back.
      entry.overtaken && !owned(opId(entry.op)) ? values : apply(values, latest(entry))
    , values)
  }

  // The store's own removal: the engine's rows, its own registry, its own
  // local copy.
  let forget = rids => {
    binding.removed(rids)
    let gone = Set.fromArray(rids)
    registry->Dict.forEach(record =>
      if record.ids->Array.some(rid => gone->Set.has(rid)) {
        record.ids = record.ids->Array.filter(rid => !(gone->Set.has(rid)))
        persistRecord(record)
      }
    )
    rids->Array.forEach(dropRow)
  }

  // The store's own write of one row: into the engine, into the registry,
  // into local storage.
  let show = value => {
    binding.place(value)
    join([value])
  }
  let place = value => {
    show(value)
    putRow(value)
  }

  // Remote truth from a source that is not the follow of a scope.
  let deliver = value => {
    binding.changed([value])
    if joinRegistry(value) && !owned(id(value)) {
      putRow(value)
    }
  }

  // Written each time: storage can have lost the run that put it in memory.
  let enter = (keep: keep, rid) => {
    keep.ids->Set.add(rid)
    persist.set(~tag=memberTag(keep.scope), ~key=rid, Some("1"))
  }
  let exit = (keep: keep, rid) => {
    keep.ids->Set.delete(rid)->ignore
    persist.set(~tag=memberTag(keep.scope), ~key=rid, None)
  }

  // Close the follow. The queries it kept fresh go back to periodic refresh.
  let stop = (~next=Idle, keep: keep) => {
    let {following} = keep
    keep.following = next
    tell(keep)
    // `end` on a query that has no answer yet would leave it with none.
    asking(keep.scope)->Array.forEach(({query, channel}) =>
      if recorded->Dict.get(key(query)) === Value(Fresh) {
        channel.end()
      }
    )
    switch following {
    | Open({close}) => close()
    | Idle | Stalled => ()
    }
  }

  // The answer of a query in a complete scope: the rows of the scope that match.
  let answer = async (keep: keep, asked) =>
    if keep.stamp !== None && asked->Array.length > 0 {
      let ids = keep.ids->Set.toArray
      let rows = decodeRows(await read(~tag=rowTag, ~keys=ids))
      let whole = rows->Array.length === ids->Array.length
      if !whole {
        // Storage lost a row. Without its stamp, the scope is downloaded again.
        keep.stamp = None
        stop(keep)
        persist.set(~tag=keepTag, ~key=keep.scope, Some(encodeKeep({scope: keep.scope})))
      }
      asked->Array.forEach(({query, channel}) => {
        // A remove can be saved while the rows are read.
        let rows = applyPending(
          query,
          rows->Array.filter(row => keep.ids->Set.has(id(row)) && matches(query, row)),
        )
        switch claimOf(keep) {
        | Partial => channel.partial(rows)
        | Local => channel.local(rows)
        | Fresh =>
          recorded->Dict.set(key(query), Fresh)
          channel.live(rows)
        }
      })
    }

  // The remote can have moved or deleted a row that a refusal puts back, and its
  // sources do not say it again. So each query that shows the row, before or
  // after, is asked again.
  let doubt = row =>
    held->Dict.forEachWithKey(({query, scope, channel} as asked, k) => {
      let listed = switch registry->Dict.get(k) {
      | Value({ids}) => ids->Array.includes(id(row))
      | Null | Undefined => false
      }
      if listed || matches(query, row) {
        switch completed(scope) {
        | Some(keep) => queue(() => answer(keep, [asked]))
        | None =>
          if recorded->Dict.get(k) === Value(Fresh) {
            channel.end()
          }
        }
      }
    })

  // The row of a kept scope, as the remote said it last.
  let restore = rid =>
    queue(async () => {
      let stored =
        (await read(~tag=rowTag, ~keys=[rid]))->Array.filterMap(value =>
          parseRow(value)->Nullable.toOption
        )
      if pending(rid) === None {
        stored->Array.forEach(value => {
          doubt(value)
          binding.changed([value])
          join([value])
        })
      }
    })

  // Only its scopes show the row again: the other queries hear their own source.
  let reread = concerned =>
    index->Dict.forEach(keep =>
      if concerned(keep) {
        queue(() => answer(keep, asking(keep.scope)))
      }
    )

  let conflict = (change, remote) =>
    switch change {
    | Created({edited}) => CreateConflict({edited, remote})
    | Updated({base, edited}) => UpdateConflict({base, edited, remote})
    | Removed({base}) => RemoveConflict({base, remote})
    | Clean(_) => throw(Invalid_argument("clean values cannot conflict"))
    }

  let failed = (change, message, kind) =>
    switch change {
    | Created({edited}) => CreateFailed({edited, message, kind})
    | Updated({base, edited}) => UpdateFailed({base, edited, message, kind})
    | Removed({base}) => RemoveFailed({base, message, kind})
    | Clean(_) => throw(Invalid_argument("clean values cannot fail"))
    }

  let merged = (change, remoteValue) => {
    let accepted = ref(false)
    Tilia.batch(() => accepted := merge(~change, ~remote=remoteValue))
    accepted.contents
  }

  // The edit that waits starts from the row that was sent. The remote answers with
  // `value`: what the person did not edit since comes from there. A merge that
  // declines leaves the edit whole: it is no conflict with the person's own write.
  let carry = (entry: outboxOp<'a>, value) =>
    switch (entry.op, entry.next) {
    | (Upsert({value: base}), Some(Upsert({value: edited}))) =>
      merged(Updated({base, edited}), value)->ignore
    | _ => ()
    }

  // After a merge: the write starts from the row that the remote has now.
  let rebase = (entry: outboxOp<'a>, change, value) => {
    switch change {
    | Created({edited}) | Updated({edited}) =>
      carry(entry, edited)
      let sent = snapshot(edited)
      entry.change = Some(Updated({base: value, edited}))
      entry.sent = Some(sent)

      // With a write behind it, this one changes no more.
      entry.op = Upsert({value: entry.next === None ? edited : sent})
    | Removed(_) => entry.remote = Some(value)
    | Clean(_) => ()
    }
    persistOp(entry)
  }

  let shown = (entry, remoteValue) =>
    switch latest(entry) {
    | Upsert({value}) => value
    | Remove(_) => remoteValue
    }

  let rec reconcile = remoteValue => {
    let rid = id(remoteValue)
    switch pending(rid) {
    | Some(entry) =>
      if entry.overtaken && !owned(rid) {
        // The device has the row again.
        entry.overtaken = false
      }
      switch entry.change {
      | None if entry.next === None =>
        confirmed(entry)
        remoteValue
      | Some(change) if merged(change, remoteValue) =>
        rebase(entry, change, remoteValue)
        shown(entry, remoteValue)
      // The answer about the one in flight decides.
      | _ if entry.flight && entry.next !== None => shown(entry, remoteValue)
      | change if entry.next !== None =>
        advance(entry, change)
        reconcile(remoteValue)
      | change =>
        confirmed(entry)
        change->Option.forEach(change =>
          addRejection(~seq=entry.seq, conflict(change, remoteValue))
        )
        // Every list: the edit joined some, and a live one is not asked again.
        binding.changed([remoteValue])
        join([remoteValue])
        remoteValue
      }
    | None =>
      switch binding.item(rid) {
      | Some(current) if merged(Clean({value: current}), remoteValue) => current
      | _ => remoteValue
      }
    }
  }

  // When a follow, a `drop` or a refusal last spoke about a row, counted in turns. A request
  // that was sent before does not speak for that row.
  let turn = ref(0)
  let spoken: Map.t<string, int> = Map.make()
  // An answer asked before can still have a row that is gone.
  let speak = rid => {
    turn := turn.contents + 1
    spoken->Map.set(rid, turn.contents)
  }
  let overtook = (name, since) => spoken->Map.get(name)->Option.mapOr(false, turn => turn > since)
  let batchTag = (keep: keep) => "batch:" ++ keep.scope

  // While the kept scopes are read, an answer to a write would not know its row.
  let ready = ref(true)

  // What can be sent now. A transaction waits until none of its rows has an
  // older write to send, and what came after it waits too: it can need its rows.
  let sendable = () => {
    // The transactions that wait.
    let split = Set.make()
    outbox->Array.forEach(({?next, ?group}) =>
      switch (next, group) {
      | (Some(_), Some(group)) => split->Set.add(group)
      | _ => ()
      }
    )
    let rec select = () => {
      let known = split->Set.size
      let waits = ref(false)
      let found = outbox->Array.filter(({flight, ?next, ?group}) =>
        switch next {
        | _ if flight => false
        // The older write itself.
        | Some(_) => true
        | None =>
          waits := waits.contents || group->Option.mapOr(false, group => split->Set.has(group))
          if waits.contents {
            group->Option.forEach(group => split->Set.add(group))
          }
          !waits.contents
        }
      )
      // One that waits can have a row before the first that waits.
      split->Set.size === known ? found : select()
    }
    select()
  }

  // One push carries every pending op not already in flight, in order.
  let rec pushPending = () =>
    if ready.contents && remote.online.value && running.contents === None {
      let batch = sendable()
      if batch->Array.length > 0 {
        batch->Array.forEach(entry => {
          entry.flight = true
          if entry.next === None {
            entry.group = None
          }
          entry.sent = switch entry.op {
          | Upsert({value}) => Some(snapshot(value))
          | Remove(_) => None
          }
        })
        // Copies: a merge can rebase a write while its push is out, and the
        // answer is about what was sent.
        let ops = batch->Array.map(({op, change, ?remote}) => {
          let base = switch change {
          | Some(Updated({base})) => Some(snapshot(base))
          | Some(Removed({base})) => Some(snapshot(remote->Option.getOr(base)))
          | Some(Created(_) | Clean(_)) | None => None
          }
          switch op {
          | Upsert({value}) => Upsert({value: snapshot(value), ?base})
          | Remove({id}) => Remove({id, ?base})
          }
        })
        let resent = (entry, edited) =>
          switch ops->Arr.at(batch->Array.indexOf(entry)) {
          | Value(Upsert({value})) => sortedStringify(value) === sortedStringify(edited)
          | Value(Remove(_)) | Null | Undefined => false
          }
        let settled = ref(false)
        let sent = turn.contents
        let valid = current()
        // `Store.make` sends the next operation after each answer. After a
        // `clear` it must find none.
        let active = () => {
          if !settled.contents && !valid() {
            settled := true
            ops->Array.splice(~start=0, ~remove=ops->Array.length, ~insert=[])
          }
          !settled.contents
        }
        // The views hear an answer at its end: one that throws must not leave a
        // write half answered.
        let hear = fn =>
          if active() {
            Tilia.batch(fn)
          }
        // `set`, `removed`, `conflict` and `reject` answer one operation.
        // `retry` and `fail` apply to every operation in the push that has
        // not been answered. Answering is not settling: `conflict` leaves the
        // operation pending so the rebased value still has to reach the
        // server.
        let answered: array<outboxOp<'a>> = []
        let waiting = entry => outbox->Array.includes(entry) && !(answered->Array.includes(entry))
        let findUpsert = vid =>
          batch->Array.find(entry =>
            waiting(entry) &&
            switch entry.op {
            | Upsert({value}) => id(value) === vid
            | Remove(_) => false
            }
          )
        let findRemove = rid =>
          batch->Array.find(entry =>
            waiting(entry) &&
            switch entry.op {
            | Remove({id}) => id === rid
            | Upsert(_) => false
            }
          )
        // A follow said since what the row is: the answer is older.
        let overruled = entry => entry.overtaken || overtook(opId(entry.op), sent)
        let findAny = rid => batch->Array.find(entry => waiting(entry) && opId(entry.op) === rid)

        // Put the local value back where the server says it never moved, and
        // keep the refused work rather than losing it.
        let refused = (entry: outboxOp<'a>, message, kind) => {
          let change = entry.change
          let rid = opId(entry.op)
          confirmed(entry)
          speak(rid)
          switch change {
          | _ if owned(rid) =>
            // At once: a write made before the stored row is read starts from it.
            switch change {
            | Some(Updated({base}) | Removed({base})) =>
              binding.changed([base])
              join([base])
            | _ => binding.removed([rid])
            }
            restore(rid)
          | Some(Created(_)) => forget([rid])
          | Some(_) if entry.overtaken => forget([rid])
          | Some(Updated({base}))
          | Some(Removed({base})) =>
            let row = entry.remote->Option.getOr(base)
            doubt(row)
            place(row)
          | Some(Clean(_))
          | None => ()
          }
          switch change {
          | Some(change) => addRejection(~seq=entry.seq, failed(change, message, kind))
          | None => ()
          }
        }
        // The last edit has in it what was refused, and gets its own answer.
        let revert = (entry: outboxOp<'a>, message, kind) =>
          if entry.next === None {
            refused(entry, message, kind)
          } else {
            advance(entry, entry.change)
            if entry.change === None {
              // A refused new row that was removed: nothing to send.
              confirmed(entry)
            }
          }

        // The row as the person has it, after a merge wrote to it.
        let stay = (entry: outboxOp<'a>) =>
          switch entry.op {
          | Upsert({value}) if owned(id(value)) => show(value)
          | Upsert({value}) if !entry.overtaken => place(value)
          // It waits to be removed, so it does not show.
          | Upsert(_) | Remove(_) => ()
          }

        remote.push(
          ops,
          {
            set: value => {
              hear(() => {
                switch findUpsert(id(value)) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  let waits = entry.next !== None
                  if waits {
                    carry(entry, value)
                    advance(entry, Some(Clean({value: value})))
                  } else {
                    confirmed(entry)
                  }
                  if !overruled(entry) {
                    // It is in its scopes at once: its follow can be late. But
                    // a batch since can have said already that it left.
                    held->Dict.forEach(({query, scope}) =>
                      switch completed(scope) {
                      | Some(keep) if matches(query, value) && !overtook(batchTag(keep), sent) =>
                        enter(keep, id(value))
                      | _ => ()
                      }
                    )
                    waits ? owned(id(value)) ? putRow(value) : () : place(value)
                  } else if waits {
                    ()
                  } else if owned(id(value)) {
                    // What the follow said can have this write in it already.
                    restore(id(value))
                  } else {
                    // It left its scope, and another list keeps it in memory.
                    binding.item(id(value))->Option.forEach(doubt)
                  }
                  if waits {
                    stay(entry)
                    pushPending()
                  }
                | None => ()
                }
              })
            },
            removed: rid => {
              hear(() => {
                switch findRemove(rid) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  let waits = entry.next !== None
                  waits ? advance(entry, None) : confirmed(entry)
                  if owned(rid) {
                    if overruled(entry) {
                      reread(keep => keep.ids->Set.has(rid))
                    } else {
                      index->Dict.forEach(keep =>
                        if keep.ids->Set.has(rid) {
                          exit(keep, rid)
                        }
                      )
                      dropRow(rid)
                    }
                  }
                  if waits {
                    stay(entry)
                    pushPending()
                  }
                | None => ()
                }
              })
            },
            conflict: value => {
              hear(() => {
                switch findAny(id(value)) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  let rid = id(value)
                  // An old answer does not go over what the follow said.
                  let stands = value =>
                    switch (owned(rid), overruled(entry)) {
                    | (true, true) => restore(rid)
                    | (false, true) if entry.overtaken => forget([rid])
                    // Released since.
                    | (false, true) =>
                      doubt(value)
                      place(value)
                    | (_, false) => place(value)
                    }
                  // A merge that changes nothing would send the refused write
                  // again at each heartbeat, for the same answer.
                  let rebased = change =>
                    (!entry.overtaken || owned(rid)) &&
                    merged(change, value) &&
                    switch change {
                    | Created({edited}) | Updated({edited}) =>
                      entry.next !== None || !resent(entry, edited)
                    | Removed(_) | Clean(_) => true
                    }
                  let rec settle = () =>
                    switch (entry.change, entry.op) {
                    // Still pending: the heartbeat pushes the rebased value.
                    // Retrying here would let a server that keeps conflicting
                    // spin the outbox.
                    | (Some(change), Upsert(_)) if rebased(change) =>
                      rebase(entry, change, value)
                      if entry.next !== None {
                        advance(entry, Some(Clean({value: value})))
                      }
                      entry.flight = false
                      stay(entry)
                    | (change, _) if entry.next !== None =>
                      advance(entry, change)
                      settle()
                    | (Some(change), Remove(_)) if rebased(change) =>
                      rebase(entry, change, value)
                      entry.flight = false
                    // A remove of a row that the store did not know: now it does.
                    | (None, _) =>
                      entry.change = Some(Removed({base: value}))
                      entry.flight = false
                      persistOp(entry)
                    | (Some(change), _) =>
                      confirmed(entry)
                      addRejection(~seq=entry.seq, conflict(change, value))
                      stands(value)
                    }
                  settle()
                | None => ()
                }
              })
            },
            reject: (rid, message, ~kind=Refused) => {
              hear(() => {
                switch findAny(rid) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  let waits = entry.next !== None
                  revert(entry, message, kind)
                  if waits {
                    pushPending()
                  }
                | None => ()
                }
              })
            },
            retry: () => {
              if active() {
                settled := true
                batch->Array.forEach(entry =>
                  if waiting(entry) {
                    entry.next === None ? entry.flight = false : advance(entry, entry.change)
                  }
                )
              }
            },
            fail: message =>
              hear(() => {
                settled := true
                // Write order: a cascade is refused cause-first, so working
                // down `status.rejected` retries the cause before the
                // consequence.
                let left = batch->Array.filter(waiting)
                let waits = left->Array.some(entry => entry.next !== None)
                left->Array.forEach(entry => revert(entry, message, Refused))
                if waits {
                  pushPending()
                }
              }),
          },
        )
      }
    }

  // The write goes with the transaction that runs, and so does each one that it
  // had to go with before.
  let gather = (entry: outboxOp<'a>) =>
    running.contents->Option.forEach(({group}) => {
      switch entry.group {
      | Some(_) as before if before !== Some(group) =>
        outbox->Array.forEach(other =>
          if other.group === before {
            other.group = Some(group)
            persistOp(other)
          }
        )
      | _ => ()
      }
      entry.group = Some(group)
    })

  let enqueue = (change, op: op<'a>) => {
    let entry = switch pending(opId(op)) {
    | Some(entry) if entry.flight || entry.next !== None =>
      if entry.next === None {
        entry.sent->Option.forEach(value => entry.op = Upsert({value: value}))

        // A merge that the answer needs writes to a copy, not to the new edit.
        entry.change = entry.change->Option.map(snapshot)
      }
      entry.next = Some(op)
      entry
    | Some(current) =>
      let {seq, overtaken, ?sent, ?group} = current
      let entry = {seq, op, change, flight: false, overtaken, ?sent, ?group}
      let i = outbox->Array.indexOf(current)
      outbox->Array.splice(~start=i, ~remove=1, ~insert=[entry])
      entry
    | None =>
      let seq = Math.max(now(), nextSeq.contents)
      nextSeq := seq +. 1.0
      let entry = {seq, op, change, flight: false, overtaken: false}
      outbox->Array.push(entry)
      entry
    }
    gather(entry)
    persistOp(entry)
    syncPending()
    pushPending()
  }

  let changeOf = (rid, op) =>
    over(
      switch pending(rid) {
      | Some({change}) => change
      | None => binding.item(rid)->Option.map(base => Clean({value: base}))
      },
      op,
    )

  // The views hear a write at its end: one that throws must not stop it before
  // the outbox.
  let write = (rid, job) =>
    Tilia.batch(() =>
      asWrite(() => {
        switch running.contents {
        | Some({rows}) if !(rows->Map.has(rid)) => rows->Map.set(rid, binding.item(rid))
        | _ => ()
        }
        job()
      })
    )

  // Join or un-join optimistic upserts on every in-memory query.
  let upsert = value =>
    write(id(value), () => {
      // The outbox holds the row the engine shows, not the object it was made
      // from: a merge writes to it, and a view has to be told.
      let value = Tilia.tilia(value)
      let vid = id(value)
      // A new write on an id speaks for it: whatever was refused is history.
      dropRejection(vid)->ignore
      let change = changeOf(vid, Upsert({value: value}))
      binding.place(value)
      let kept = owned(vid)
      if !joinRegistry(value) && !kept {
        // A synthetic record keeps an otherwise unreferenced row reachable.
        let record = {key: syntheticPrefix ++ vid, query: Undefined, ids: [vid], lastSeen: now()}
        registry->Dict.set(record.key, record)
        persistRecord(record)
      }
      if !kept {
        putRow(value)
      }
      enqueue(change, Upsert({value: value}))
    })

  // Remove optimistically from memory, loaded query records, and local storage.
  let remove = rid =>
    write(rid, () => {
      dropRejection(rid)->ignore
      let op = Remove({id: rid})
      let change = changeOf(rid, op)
      forget([rid])
      switch pending(rid) {
      | Some({op: Remove(_)} as entry) =>
        entry.next = None
        if !entry.flight {
          gather(entry)
        }
        persistOp(entry)
      // The remote never had it.
      | Some({next: ?None, sent: ?None, change: Some(Created(_))} as entry) =>
        confirmed(entry)
        speak(rid)
      | _ => enqueue(change, op)
      }
    })

  // What the memory has now. Answers with what puts it back.
  let remember = () => {
    let putRows = binding.remember()
    let entries = outbox->Array.map(entry => (entry, copy(entry)))
    let records = Map.fromArray(registry->Dict.entries->Array.map(((k, {ids})) => (k, ids)))
    let refused = status.rejected->Array.map(rejection => (seqOf(rejection), rejection))
    rows => {
      outbox->Array.splice(
        ~start=0,
        ~remove=outbox->Array.length,
        ~insert=entries->Array.map(((entry, saved)) => {
          putBack(entry, saved)
          entry
        }),
      )
      syncPending()
      refused->Array.forEach(((seq, rejection)) =>
        if !(status.rejected->Array.includes(rejection)) {
          insertRejection(~seq, rejection)
        }
      )
      putRows(rows)
      registry
      ->Dict.entries
      ->Array.forEach(((k, record)) =>
        switch records->Map.get(k) {
        | Some(ids) => record.ids = ids
        | None if k->String.startsWith(syntheticPrefix) => registry->Dict.delete(k)
        // A query that the transaction was the first to read.
        | None =>
          record.ids = record.ids->Array.filter(rid => rows->Map.get(rid) !== Some(None))
          persistRecord(record)
        }
      )
    }
  }

  // Memory changes at once, so the function reads what it wrote. Storage and the
  // remote hear of it at the end, in one run and in one push, or never.
  let transaction = job =>
    if running.contents !== None {
      job()
    } else {
      let thrown = ref(None)
      Tilia.batch(() => {
        let valid = current()
        let putBack = remember()
        let made = {group: Math.random(), sets: Map.make(), rows: Map.make()}
        running := Some(made)
        thrown := attempt(job)
        running := None
        let failed = thrown.contents !== None
        if valid() {
          if failed {
            putBack(made.rows)
          }
          made.sets->Map.forEach(({tag, key, value, own}) =>
            if !(failed && own) {
              persist.set(~tag, ~key, value)
            }
          )
        }
        pushPending()
      })
      rethrow(thrown.contents)
    }

  // Server truth for one row, joined like an upsert. The row stays in RAM
  // only while some in-memory query matches it, and is persisted only while
  // some query record lists it. Freshness is untouched: fresh / refresh
  // scheduling stay owned by the per-query read channel.
  let receiveChanged = values =>
    Tilia.batch(() =>
      values->Array.forEach(value => {
        let value = reconcile(value)
        let vid = id(value)
        switch pending(vid)->Option.map(latest) {
        | Some(Remove(_)) => forget([vid])
        | _ => deliver(value)
        }
      })
    )

  // The remote no longer has the row of a write that waits.
  let refuse = (entry: outboxOp<'a>) => {
    let change = over(entry.change, latest(entry))
    confirmed(entry)
    switch change {
    | Some(Created({edited})) => addRejection(~seq=entry.seq, CreateConflict({edited: edited}))
    | Some(Updated({base, edited})) => addRejection(~seq=entry.seq, UpdateConflict({base, edited}))
    | Some(Removed(_))
    | Some(Clean(_))
    | None => ()
    }
  }

  let receiveRemoved = ids =>
    Tilia.batch(() => {
      ids->Array.forEach(rid => {
        // Only the follow of a kept scope says that a row left it.
        switch pending(rid) {
        // The person's own remove, before its answer.
        | Some({op: Remove(_), next: _}) => ()
        | Some(entry) if !owned(rid) =>
          refuse(entry)
          forget([rid])
        | _ => forget([rid])
        }
      })
      reread(keep => ids->Array.some(rid => keep.ids->Set.has(rid)))
    })

  // Rows left a scope. An open query of no complete scope is answered by its own
  // source, so it keeps a row that it lists, which is an ordinary one again.
  let leave = (keep: keep, left) => {
    left->Array.forEach(rid =>
      switch pending(rid) {
      | _ if owned(rid) => ()
      | Some({flight: false, next: ?None, change: Some(Created(_) | Updated(_))} as entry) =>
        refuse(entry)
        switch entry.change {
        | Some(Updated({base})) =>
          doubt(base)
          deliver(base)
        | _ => binding.removed([rid])
        }
      | _ => ()
      }
    )
    let others = held->Dict.entries->Array.filter(((_, {scope})) => scope !== Some(keep.scope))
    let scoped = others->Array.filter(((_, {scope})) => completed(scope) !== None)
    let listed = Set.fromArray(
      others->Array.flatMap(((k, {scope})) =>
        switch registry->Dict.get(k) {
        | Value(record) if completed(scope) === None => record.ids
        | _ => []
        }
      ),
    )
    let hidden = left->Array.filter(rid =>
      switch binding.item(rid) {
      | Some(row) if listed->Set.has(rid) =>
        if !owned(rid) {
          putRow(row)
        }
        false
      | Some(row) => !(scoped->Array.some(((_, {query})) => matches(query, row)))
      | None => true
      }
    )
    left->Array.forEach(rid =>
      switch pending(rid) {
      | Some(entry) if !owned(rid) =>
        entry.overtaken = !(listed->Set.has(rid))
        persistOp(entry)
      | _ => ()
      }
    )
    binding.removed(hidden)
    forget(hidden->Array.filter(rid => !owned(rid)))
  }

  // Rows and stamp go in one run of `set`, the stamp last. Storage is asked for
  // it: a stamp never covers a row that storage lost.
  let batch = async (keep: keep, rows, left, stamp) => {
    turn := turn.contents + 1
    spoken->Map.set(batchTag(keep), turn.contents)
    rows->Array.forEach(row => {
      let rid = id(row)
      putRow(row)
      enter(keep, rid)
      spoken->Map.set(rid, turn.contents)
    })
    left->Array.forEach(rid => {
      exit(keep, rid)
    })
    let written = encodeKeep({scope: keep.scope, stamp})
    persist.set(~tag=keepTag, ~key=keep.scope, Some(written))
    let stored = (await read(~tag=keepTag, ~keys=[keep.scope]))->Array.get(0)
    if stored !== Some(written) {
      // A database that closed has no stamp.
      keep.stamp =
        stored->Option.flatMap(value =>
          switch parseKeep(value) {
          | Value({?stamp}) => stamp
          | Null | Undefined => None
          }
        )
      keep.ids = Set.fromArray(await readKeys(memberTag(keep.scope)))
      stop(keep, ~next=Stalled)
    } else {
      let first = keep.stamp === None
      keep.stamp = Some(stamp)
      tell(keep)
      let asked = asking(keep.scope)
      Tilia.batch(() => {
        let shown =
          rows
          ->Array.map(reconcile)
          ->Array.filter(value =>
            switch pending(id(value))->Option.map(latest) {
            | Some(Remove(_)) => false
            | _ =>
              binding.item(id(value)) !== None ||
                held->Dict.values->Array.some(({query}) => matches(query, value))
            }
          )
        binding.changed(shown)
        join(shown)
        leave(keep, left)
      })

      // The scope can still list a row that another query keeps in memory.
      if first || left->Array.some(rid => binding.item(rid) !== None) {
        await answer(keep, asked)
      }
    }
  }

  // A row of the last fetched answer that is not in the scope: the app named a
  // false scope. From now on the scope answers, so the record goes.
  let check = (keep: keep) =>
    asking(keep.scope)->Array.forEach(({query, channel}) => {
      let k = key(query)
      switch registry->Dict.get(k) {
      | Value(record) =>
        record.ids
        ->Array.find(rid => !(keep.ids->Set.has(rid)) && pending(rid) === None)
        ->Option.forEach(rid =>
          channel.fail(`row "${rid}" answers this query and is not in scope "${keep.scope}"`)
        )
        registry->Dict.delete(k)
        persist.set(~tag=queryTag, ~key=k, None)
      | Null | Undefined => ()
      }
    })

  // Merge only persisted queries absent from the write-through mirror.
  let mirror = values =>
    values->Array.forEach(value =>
      switch parseRecord(value) {
      | Value(record) =>
        switch registry->Dict.get(record.key) {
        | Value(_) => ()
        | Null | Undefined => registry->Dict.set(record.key, record)
        }
      | Null | Undefined => ()
      }
    )

  let release = (keep: keep) => {
    stop(keep)

    // An answer that waits in the queue has no scope to read any more.
    keep.stamp = None
    index->Dict.delete(keep.scope)
    listed := false
    persist.set(~tag=keepTag, ~key=keep.scope, None)
    keep.ids->Set.forEach(rid => persist.set(~tag=memberTag(keep.scope), ~key=rid, None))
  }

  let drop = async ({scope: scopeOf}: scopeConfig<'query, 'a>, scope) => {
    mirror(await read(~tag=queryTag))
    let gone = Set.make()
    let queries = asking(scope)->Array.map(({query}) => query)
    switch index->Dict.get(scope) {
    | Value(keep) =>
      release(keep)
      keep.ids->Set.forEach(rid => gone->Set.add(rid))
    | Null | Undefined => ()
    }
    registry->Dict.forEach(record =>
      switch record.query {
      | Value(query) if scopeOf(query) === Some(scope) =>
        queries->Array.push(query)
        record.ids->Array.forEach(rid => gone->Set.add(rid))
        registry->Dict.delete(record.key)
        persist.set(~tag=queryTag, ~key=record.key, None)
      | _ => ()
      }
    )
    outbox->Array.forEach(({op, change, ?remote, ?next}) => {
      let rows = switch change {
      | Some(Created({edited})) => [edited]
      | Some(Updated({base, edited})) => [base, edited]
      | Some(Removed({base})) => [base, remote->Option.getOr(base)]
      | Some(Clean(_)) | None => []
      }
      let rows = switch next {
      | Some(Upsert({value})) => [...rows, value]
      | Some(Remove(_)) | None => rows
      }
      if rows->Array.some(row => queries->Array.some(matches(_, row))) {
        gone->Set.add(opId(op))
      }
    })
    let gone = Set.fromArray(gone->Set.toArray->Array.filter(rid => !owned(rid)))
    let robbed =
      held
      ->Dict.entries
      ->Array.filter(((k, _)) =>
        recorded->Dict.get(k) === Value(Fresh) &&
          switch registry->Dict.get(k) {
          | Value(record) => record.ids->Array.some(rid => gone->Set.has(rid))
          | Null | Undefined => false
          }
      )
    turn := turn.contents + 1
    // A request of the scope can bring rows that the device did not know.
    spoken->Map.set(memberTag(scope), turn.contents)
    Tilia.batch(() => {
      gone->Set.forEach(rid => {
        spoken->Map.set(rid, turn.contents)
        pending(rid)->Option.forEach(
          entry => {
            entry.overtaken = true
            persistOp(entry)
          },
        )
      })
      forget(gone->Set.toArray)
      // A live query is never refreshed: its source is asked again.
      robbed->Array.forEach(((_, {channel})) => channel.end())
    })
  }

  // A follow opens at `keep` or at a heartbeat, and only online.
  let follow = (config: scopeConfig<'query, 'a>, keep: keep) =>
    if ready.contents && keep.following === Idle && remote.online.value {
      let active = ref(true)
      let cleanup = ref(() => ())
      let close = () => {
        active := false
        cleanup.contents()
      }
      let following = Open({live: false, close})
      keep.following = following
      let say = job =>
        queue(async () =>
          if active.contents {
            await job()
          }
        )
      let fail = message => asking(keep.scope)->Array.forEach(({channel}) => channel.fail(message))
      config.follow(
        keep.scope,
        ~stamp=keep.stamp,
        {
          whole: (rows, ~stamp) =>
            say(async () => {
              // Storage can have entries that memory does not, after a lost run.
              let left = Set.fromArray(await readKeys(memberTag(keep.scope)))
              keep.ids->Set.forEach(rid => left->Set.add(rid))
              rows->Array.forEach(row => left->Set.delete(id(row))->ignore)
              await batch(keep, rows, left->Set.toArray, stamp)
            }),
          changes: (rows, ~removed, ~stamp) =>
            say(async () =>
              if keep.stamp === None {
                fail(`the first answer of the follow of "${keep.scope}" must be the whole scope`)
                stop(keep, ~next=Stalled)
              } else {
                await batch(keep, rows, removed, stamp)
              }
            ),
          live: () =>
            say(async () => {
              switch following {
              | Open(link) => link.live = true
              | Idle | Stalled => ()
              }
              tell(keep)
              if keep.stamp !== None {
                await answer(keep, asking(keep.scope))
                check(keep)
              }
            }),
          fail: message =>
            if active.contents {
              fail(message)
            },
          end: () => say(async () => stop(keep)),
          lost: () => say(() => drop(config, keep.scope)),
          finally: teardown =>
            if active.contents {
              cleanup := teardown
            } else {
              teardown()
            },
        },
      )
    }

  // Asked before the outbox: after a `clear` by the worker before this one, a new
  // era must not come with an old outbox.
  let stored = read(~tag=eraTag, ~keys=[eraTag])

  // Boot: the outbox, oldest first, replayed if online.
  persist.get(~tag=outboxTag, ~set=values => {
    values->Array.forEach(value =>
      switch parseOp(value) {
      | Value(entry) =>
        // As in `upsert`: a view has to see what a merge writes.
        switch entry.change {
        | Some(Created({edited})) => entry.change = Some(Created({edited: Tilia.tilia(edited)}))
        | Some(Updated({base, edited})) =>
          entry.change = Some(Updated({base, edited: Tilia.tilia(edited)}))
        | _ => ()
        }
        switch entry.next {
        | Some(Upsert({value})) => entry.next = Some(Upsert({value: Tilia.tilia(value)}))
        | _ => ()
        }
        outbox->Array.push(entry)
        nextSeq := Math.max(nextSeq.contents, entry.seq +. 1.0)
      | Null | Undefined => ()
      }
    )
    outbox->Array.sort((a, b) => a.seq -. b.seq)
    syncPending()
    pushPending()
  })

  // Boot: the rejections, back in the order of the writes they refused.
  persist.get(~tag=rejectionTag, ~set=values =>
    Tilia.batch(() =>
      values->Array.forEach(
        value =>
          switch parseRejection(value) {
          | Value({seq, rejection}) => insertRejection(~seq, rejection)
          | Null | Undefined => ()
          },
      )
    )
  )

  // B+C · one find, both tiers, in the order the engine assumes: what is
  // already held answers first, and the remote answers over it. The store
  // owns which tiers exist; the engine only reads the claims.
  let findQuery = (query, channel: Channel.find<'a>) => {
    let k = key(query)
    let t = now()
    let asked = {
      query,
      scope: scopes->Option.flatMap(({scope}) => scope(query)),
      channel,
    }
    held->Dict.set(k, asked)
    lastFindAt->Dict.set(k, t)
    // A held query keeps its record alive, and a find is the store's proof
    // that someone is still asking. The engine finds an observed query again
    // at most once per refresh window, so this is one write per window —
    // which is the rate the engine's own heartbeat used to write at.
    switch registry->Dict.get(k) {
    | Value(record) =>
      record.lastSeen = t
      persistRecord(record)
    | Null | Undefined => ()
    }

    let since = ref(turn.contents)
    let overruled = name => overtook(name, since.contents)
    // Whatever tier an answer comes from, it does not speak for a row that a
    // follow or a `drop` spoke about since, and a write that waits stands over it.
    let overlay = values =>
      applyPending(
        query,
        values->Array.filterMap(value => {
          let rid = id(value)
          overruled(rid)
            ? binding.item(rid)->Option.filter(row => matches(query, row))
            : Some(value)
        }),
      )

    // Remote truth, reconciled against what is queued before anyone sees it.
    // Only its follow writes the row of a kept scope.
    let received = values => {
      let dropped = asked.scope->Option.mapOr(false, scope => overruled(memberTag(scope)))
      let values = overlay(
        (dropped ? [] : values)->Array.map(value =>
          overruled(id(value)) ? value : reconcile(value)
        ),
      )
      since := turn.contents

      // A complete scope answers the next time, from its own rows.
      if completed(asked.scope) === None {
        values->Array.forEach(value =>
          if !owned(id(value)) {
            putRow(value)
          }
        )
        recordSeen(k, query, Fresh, values->Array.map(id))
      }
      values
    }

    // What is held, and how strongly the store can speak for it.
    //
    // A query with a record recorded what it answered, so the record is the
    // answer: read those rows and claim `local`. One without has only the
    // rows themselves — scan them through `matches` and claim `partial`,
    // because a scan cannot know about rows the query has never seen.
    // `lookup` is the way out for a keyspace with an index of its own: it
    // may certify, and only then may it claim `local`.
    let recall = (record: queryRecord<'query>) =>
      persist.get(~tag=rowTag, ~keys=record.ids, ~set=values => {
        let rows = overlay(decodeRows(values))
        recordSeen(k, query, Local, rows->Array.map(id))
        channel.local(rows)
      })

    let valid = current()
    let unregistered = () =>
      switch lookup {
      | Some(lookup) =>
        lookup(
          query,
          {
            // A partial answer never records a query result: it was not one.
            partial: values => channel.partial(overlay(values)),
            local: values =>
              if valid() {
                let values = overlay(values)
                recordSeen(k, query, Local, values->Array.map(id))
                channel.local(values)
              },
          },
        )
      | None =>
        persist.get(~tag=rowTag, ~set=values =>
          channel.partial(overlay(decodeRows(values)->Array.filter(row => matches(query, row))))
        )
      }

    let remembered = () =>
      switch registry->Dict.get(k) {
      | Value(record) => recall(record)
      | Null | Undefined =>
        // The mirror is a cache of the keyspace, not a snapshot taken at boot:
        // a record an earlier session left behind is still a record.
        persist.get(~tag=queryTag, ~keys=[k], ~set=values =>
          switch values->Arr.at(0) {
          | Value(value) =>
            switch parseRecord(value) {
            | Value(record) =>
              registry->Dict.set(k, record)
              recall(record)
            | Null | Undefined => unregistered()
            }
          | Null | Undefined => unregistered()
          }
        )
      }

    let request = () =>
      if remote.online.value {
        remote.fetch(
          query,
          {
            fresh: values =>
              inTurn(() =>
                if valid() {
                  channel.fresh(received(values))
                }
              ),
            live: values =>
              inTurn(() =>
                if valid() {
                  // Its source does not repeat a row that was replaced here: ask again.
                  let replaced = values->Array.some(value => overruled(id(value)))
                  let values = received(values)
                  replaced ? channel.fresh(values) : channel.live(values)
                }
              ),
            fail: message => inTurn(() => channel.fail(message)),
            end: () => inTurn(channel.end),
            finally: channel.finally,
          },
        )
      }

    let followed = switch completed(asked.scope) {
    | Some({following: Open(_)}) => true
    | _ => false
    }
    switch completed(asked.scope) {
    | Some(_) =>
      queue(async () => {
        switch completed(asked.scope) {
        | Some(keep) => await answer(keep, [asked])
        // It was released meanwhile.
        | None => remembered()
        }

        // It was released, or storage lost a row of it: no follow speaks for it.
        if followed && completed(asked.scope) === None {
          request()
        }
      })
    | None => remembered()
    }
    if !followed {
      request()
    }
  }

  // Eviction, never dispose: the query left memory, so the store stops
  // maintaining its record and lets local expiry have it.
  let forgetQuery = query => {
    let k = key(query)
    held->Dict.delete(k)
    lastFindAt->Dict.delete(k)
    recorded->Dict.delete(k)
  }

  // Each half watches connectivity for its own reason.
  let clearOnlineStore = Tilia.watch(
    () => remote.online.value,
    online =>
      if online {
        index->Dict.forEach(keep =>
          if keep.following === Stalled {
            keep.following = Idle
          }
        )
        pushPending()
      },
  )

  // Both act on the exact record they were handed. A stale callback holding
  // a superseded rejection must not speak for the one that replaced it.
  let take = rejection =>
    status.rejected->Array.includes(rejection) && dropRejection(rejectionId(rejection))

  let discard = rejection => take(rejection)->ignore

  // The refused work goes back through the ordinary write path, so its change
  // is computed against the value that stands now, not the one it started
  // from. Copied on the way out: the record an app may still hold is history.
  // An invalid write fails each time: it stays recorded until `discard`.
  let retry = rejection =>
    Tilia.batch(() =>
      switch rejection {
      | CreateFailed({kind: Invalid})
      | UpdateFailed({kind: Invalid})
      | RemoveFailed({kind: Invalid}) => ()
      | _ if take(rejection) =>
        switch rejection {
        | CreateConflict({edited})
        | CreateFailed({edited})
        | UpdateConflict({edited})
        | UpdateFailed({edited}) =>
          upsert(snapshot(edited))
        | RemoveConflict({base})
        | RemoveFailed({base}) =>
          remove(id(base))
        }
      | _ => ()
      }
    )

  let lastPurgeAt = ref(Float.Constants.negativeInfinity)

  let purgeLocal = async t => {
    mirror(await read(~tag=queryTag))
    // Adopt homeless rows: a matching real query replaces the synthetic root.
    registry
    ->Dict.keys
    ->Array.filter(rkey => rkey->String.startsWith(syntheticPrefix))
    ->Array.forEach(rkey => {
      let rid = rkey->String.slice(~start=syntheticPrefix->String.length)
      let forgetRoot = () => {
        registry->Dict.delete(rkey)
        persist.set(~tag=queryTag, ~key=rkey, None)
      }
      switch binding.item(rid) {
      | _ if owned(rid) => forgetRoot()
      | None => () // Value unknown (earlier session): keep the synthetic root.
      | Some(value) =>
        let adopted = ref(false)
        registry->Dict.forEach(record =>
          switch record.query {
          | Value(query) if matches(query, value) =>
            if !(record.ids->Array.includes(rid)) {
              record.ids = record.ids->Array.concat([rid])
              persistRecord(record)
            }
            adopted := true
          | _ => ()
          }
        )
        if adopted.contents {
          forgetRoot()
        }
      }
    })
    // Retain records for queries the engine still holds, and date them
    // on the way past: a live query is found once, so nothing else keeps
    // its record current while it is on screen.
    registry->Dict.forEach(record =>
      switch held->Dict.get(record.key) {
      | Value(_) =>
        record.lastSeen = t
        persistRecord(record)
      | Null | Undefined =>
        if t > record.lastSeen + expiry.local {
          registry->Dict.delete(record.key)
          persist.set(~tag=queryTag, ~key=record.key, None)
        }
      }
    )
    // Mark and sweep: a row stays only while some record lists it or a kept scope
    // has it. The keys are the ids, so nothing has to be read to know what is
    // there.
    let allIds = await readKeys(rowTag)
    let marked = Set.make()
    // `dropRow` asks each kept scope: too slow for each of their rows.
    index->Dict.forEach(keep => keep.ids->Set.forEach(id => marked->Set.add(id)))
    registry->Dict.forEach(record => record.ids->Array.forEach(id => marked->Set.add(id)))
    // Pending ops root their rows because they replay after restart.
    outbox->Array.forEach(entry => marked->Set.add(opId(entry.op)))
    // So do rejections: they wait on a decision that may outlive any query.
    status.rejected->Array.forEach(rejection => marked->Set.add(rejectionId(rejection)))
    allIds->Array.forEach(id =>
      if !(marked->Set.has(id)) {
        dropRow(id)
      }
    )
  }

  // A view that throws does not stop a `clear`. The promise has no handler, so the
  // app sees the error.
  let apart = job => Promise.make((resolve, _) => resolve(Tilia.batch(job)))->ignore

  // Everything held in memory, and every answer on its way.
  let wipe = () =>
    apart(() => {
      cleared := Math.max(Date.now(), cleared.contents +. 1.0) +. Math.random()
      era := cleared.contents->Float.toString
      index->Dict.forEach(keep =>
        switch keep.following {
        | Open({close}) => close()
        | Idle | Stalled => ()
        }
      )
      index->Dict.clear
      listed := false
      publish()
      // The job that runs may wait for a read that has no answer now.
      last := Promise.resolve()
      registry->Dict.clear
      held->Dict.forEach(({query}) => forgetQuery(query))
      rejectionSeq->Dict.clear
      outbox->Array.splice(~start=0, ~remove=outbox->Array.length, ~insert=[])
      status.rejected->Array.splice(~start=0, ~remove=status.rejected->Array.length, ~insert=[])
      syncPending()
    })

  let known = ref(_ => ())

  let clear = async () => {
    clearing := clearing.contents + 1
    wipe()
    let list = tags =>
      Promise.all(
        tags->Array.map(tag =>
          Promise.make((resolve, _) => storage.keys(~tag, ~set=keys => resolve((tag, keys))))
        ),
      )
    let found = await list([rowTag, queryTag, outboxTag, rejectionTag])
    let found = switch scopes {
    | Some(_) =>
      let kept = await list([keepTag])
      let members = await list(kept->Array.flatMap(((_, keys)) => keys->Array.map(memberTag)))
      [found, kept, members]->Array.flat
    | None => found
    }
    clearing := clearing.contents - 1

    // One run of `set`: storage keeps all of it or nothing, so the era that
    // comes back proves the deletes.
    found->Array.forEach(((tag, keys)) => keys->Array.forEach(key => storage.set(~tag, ~key, None)))
    wipe()
    let written = era.contents
    storage.set(~tag=eraTag, ~key=eraTag, Some(written))
    let stored = Promise.make((resolve, _) =>
      storage.get(~tag=eraTag, ~keys=[eraTag], ~set=values => resolve(values))
    )
    ready := true
    // Not before the deletes: a view that is open asks again at once.
    apart(binding.clear)
    known.contents(written)
    if (await stored)->Arr.at(0) !== Value(written) {
      JsError.throwWithMessage("storage can still hold what was to be cleared")
    }
  }

  // B+C · the store's half of the heartbeat, run after the engine's.
  let storeTick = t => {
    // Retry transient push failures. `channel.retry()` only frees the ops; the
    // heartbeat is what decides to try again, so an app that is online and
    // idle still drains its outbox. Ops already in flight are skipped, so the
    // rate is bounded by the tick rate.
    pushPending()
    if t > lastPurgeAt.contents + expiry.local / 8.0 {
      lastPurgeAt := t
      queue(() => purgeLocal(t))
    }
    scopes->Option.forEach(config => index->Dict.forEach(keep => follow(config, keep)))
  }

  let late = async (rids, write) => {
    // Storage answers with the rows that it has only: one read for each.
    let stored = await Promise.all(
      rids->Array.map(async rid => (
        rid,
        (await read(~tag=rowTag, ~keys=[rid]))->Arr.at(0)->Nullable.toOption,
      )),
    )
    write(
      stored->Array.map(((rid, row)) =>
        switch pending(rid)->Option.map(latest) {
        // An edit that waits is in the outbox, not in the stored row.
        | Some(Upsert({value})) => Some(value)
        | _ => row->Option.flatMap(value => parseRow(value)->Nullable.toOption)
        }
      ),
    )
    stored->Array.forEach(((rid, row)) =>
      if row === None {
        pending(rid)->Option.forEach(entry => {
          entry.overtaken = true
          persistOp(entry)
          forget([rid])
        })
      }
    )
  }

  // The kept scopes are read before any other job, the first purge included.
  let alone = (said, ~lost=() => ()) => {
    known := said
    onRobbed := lost
    ready := false
    queue(async () => {
      let era = await stored
      cleared := era->Array.get(0)->Option.flatMap(era => era->Float.fromString)->Option.getOr(0.0)
      if scopes !== None {
        let entries =
          (await read(~tag=keepTag))->Array.filterMap(value => parseKeep(value)->Nullable.toOption)
        let members = await Promise.all(entries->Array.map(({scope}) => readKeys(memberTag(scope))))
        entries->Array.forEachWithIndex(({scope, ?stamp}, i) =>
          index->Dict.set(
            scope,
            {
              scope,
              stamp,
              ids: Set.fromArray(members->Array.getUnsafe(i)),
              following: Idle,
            },
          )
        )
      }
      ready := true
      listed := false
      publish()
      pushPending()
      said(era->Array.get(0)->Option.getOr(""))
    })
    Some({
      stop: async () => {
        await last.contents
        stopped := true
        // It answers after all that was written before it.
        (await read(~tag=eraTag, ~keys=[eraTag]))->ignore
      },
      settled: () => last.contents,
      safe: () =>
        Promise.make((resolve, _) =>
          storage.get(~tag=eraTag, ~keys=[eraTag], ~set=_ => resolve(!robbed.contents))
        ),
      late,
      scopes: ?(
        scopes->Option.map(config =>
          Tilia.tilia({
            kept: Tilia.lift(kept),
            keep: scope =>
              queue(async () => {
                let keep = switch index->Dict.get(scope) {
                | Value(keep) => keep
                | Null | Undefined =>
                  let keep = {scope, stamp: None, ids: Set.make(), following: Idle}
                  index->Dict.set(scope, keep)
                  listed := false
                  persist.set(~tag=keepTag, ~key=scope, Some(encodeKeep({scope: scope})))
                  keep
                }
                if keep.following === Stalled {
                  keep.following = Idle
                }
                follow(config, keep)
              }),
            release: scope =>
              queue(async () =>
                switch index->Dict.get(scope) {
                | Value(keep) => release(keep)
                | Null | Undefined => ()
                }
              ),
            drop: scope => queue(() => drop(config, scope)),
          })
        )
      ),
    })
  }

  (
    {
      online: remote.online,
      find: findQuery,
      forget: forgetQuery,
      tick: () => storeTick(now()),
      dispose: () => {
        // A job that waits does not open a follow any more.
        ready := false
        clearOnlineStore()
        index->Dict.forEach(keep => stop(keep))
      },
    },
    {
      upsert,
      remove,
      transaction,
      receive: {
        changed: values => inTurn(() => receiveChanged(values)),
        removed: ids => inTurn(() => receiveRemoved(ids)),
      },
      status,
      retry,
      discard,
      clear,
      _alone: alone,
    },
  )
}
