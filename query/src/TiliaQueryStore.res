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
  | @as("upsert") Upsert({value: 'a})
  | @as("remove") Remove({id: string})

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
}

/** The persisted form drops the transient `flight` flag. */
let encodeOp: outboxOp<'a> => string = %raw(`
function encodeOp(entry) {
  return JSON.stringify({seq: entry.seq, op: entry.op, change: entry.change});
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
      return {seq: r.seq, op: r.op, change: r.change, flight: false};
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
}

/** What this store offers the application. The heartbeat and shutdown are
 not here: they reach the store through its source, so whoever holds the
 query object drives one clock and closes one thing. */
type t<'a> = {
  upsert: 'a => unit,
  remove: string => unit,
  receive: receive<'a>,
  status: status<'a>,
  retry: rejection<'a> => unit,
  discard: rejection<'a> => unit,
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
          reply(outcome)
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
  {schema, expiry, remote, persist, ?lookup, ?merge}: config<'query, 'a>,
  binding: binding<'a>,
) => {
  let {id, matches, key, now, _} = schema
  let merge = switch merge {
  | Some(merge) => merge
  | None => byMember({})
  }

  // Rows live in the keyspace beside the bookkeeping. Nothing is optional
  // here any more: a store with no persistence configured has a keyspace
  // that forgets when the process does, which is the same code path.
  let rowTag = rowTag
  let putRow = value => persist.set(~tag=rowTag, ~key=id(value), Some(encodeRow(value)))
  let dropRow = rid => persist.set(~tag=rowTag, ~key=rid, None)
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
  let held: dict<'query> = Dict.make()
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

  // B · which query records list this row, and whether any of them does —
  // the answer decides whether local storage keeps a copy. Only records for
  // held queries are maintained here; a record for a query that left memory
  // is repaired by the purge instead.
  let joinRegistry = value => {
    let vid = id(value)
    held->Dict.forEachWithKey((query, k) =>
      switch registry->Dict.get(k) {
      | Value(record) =>
        if matches(query, value) {
          if !(record.ids->Array.includes(vid)) {
            // Do not mutate in place: the value may be shared.
            record.ids = record.ids->Array.concat([vid])
            persistRecord(record)
          }
        } else if record.ids->Array.includes(vid) {
          record.ids = record.ids->Array.filter(i => i !== vid)
          persistRecord(record)
        }
      | Null | Undefined => ()
      }
    )
    let listed = ref(false)
    registry->Dict.forEach(record =>
      if record.ids->Array.includes(vid) {
        listed := true
      }
    )
    listed.contents
  }

  // Track queued writes in order and persist them for restart recovery.
  let (pending_, setPending) = Tilia.signal(0)
  let status: status<'a> = Tilia.tilia({pending: Tilia.lift(pending_), rejected: []})
  let outboxTag = "outbox"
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
      persist.set(~tag=rejectionTag, ~key=rid, None)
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
    outbox->Arr.reduce((values, {op}) => apply(values, op), values)
  }

  // The store's own removal: the engine's rows, its own registry, its own
  // local copy.
  let forget = rid => {
    binding.removed([rid])
    registry->Dict.forEach(record =>
      if record.ids->Array.includes(rid) {
        record.ids = record.ids->Array.filter(i => i !== rid)
        persistRecord(record)
      }
    )
    dropRow(rid)
  }

  // The store's own write of one row: into the engine, into the registry,
  // into local storage.
  let place = value => {
    binding.place(value)
    joinRegistry(value)->ignore
    putRow(value)
  }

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

  let reconcile = remoteValue => {
    let rid = id(remoteValue)
    switch pending(rid) {
    | Some(entry) =>
      switch entry.change {
      | None =>
        confirmed(entry)
        remoteValue
      | Some(change) =>
        if merged(change, remoteValue) {
          let (next, value) = switch change {
          | Created({edited})
          | Updated({edited}) => (Updated({base: remoteValue, edited}), edited)
          | Removed({base}) => (Removed({base: base}), base)
          | Clean({value}) => (Clean({value: value}), value)
          }
          entry.change = Some(next)
          switch next {
          | Updated({edited}) => entry.op = Upsert({value: edited})
          | _ => ()
          }
          persistOp(entry)
          value
        } else {
          confirmed(entry)
          addRejection(~seq=entry.seq, conflict(change, remoteValue))
          // In every list, also when the answer that brought the row is too old to
          // show: else `retry` starts from the refused edit, and finds no edit in it.
          binding.changed([remoteValue])
          joinRegistry(remoteValue)->ignore
          remoteValue
        }
      }
    | None =>
      switch binding.item(rid) {
      | Some(current) if merged(Clean({value: current}), remoteValue) => current
      | _ => remoteValue
      }
    }
  }

  // One push carries every pending op not already in flight, in order.
  let pushPending = () =>
    if remote.online.value {
      let batch = outbox->Array.filter(entry => !entry.flight)
      if batch->Array.length > 0 {
        batch->Array.forEach(entry => entry.flight = true)
        // Copies: a merge can rebase a write while its push is out, and the
        // answer is about what was sent.
        let ops = batch->Array.map(({op}) =>
          switch op {
          | Upsert({value}) => Upsert({value: snapshot(value)})
          | Remove(_) => op
          }
        )
        let resent = (entry, edited) =>
          switch ops->Arr.at(batch->Array.indexOf(entry)) {
          | Value(Upsert({value})) => sortedStringify(value) === sortedStringify(edited)
          | Value(Remove(_)) | Null | Undefined => false
          }
        let settled = ref(false)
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
        let findAny = rid => batch->Array.find(entry => waiting(entry) && opId(entry.op) === rid)

        // Put the local value back where the server says it never moved, and
        // keep the refused work rather than losing it.
        let revert = (entry: outboxOp<'a>, message, kind) => {
          let change = entry.change
          confirmed(entry)
          switch change {
          | Some(Created({edited})) => forget(id(edited))
          | Some(Updated({base}))
          | Some(Removed({base})) =>
            place(base)
          | Some(Clean(_))
          | None => ()
          }
          switch change {
          | Some(change) => addRejection(~seq=entry.seq, failed(change, message, kind))
          | None => ()
          }
        }

        remote.push(
          ops,
          {
            set: value => {
              if !settled.contents {
                switch findUpsert(id(value)) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  confirmed(entry)
                  place(value)
                | None => ()
                }
              }
            },
            removed: rid => {
              if !settled.contents {
                switch findRemove(rid) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  confirmed(entry)
                | None => ()
                }
              }
            },
            conflict: value => {
              if !settled.contents {
                switch findAny(id(value)) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  switch entry.change {
                  | None =>
                    // Nothing local to rebase: the server value stands.
                    confirmed(entry)
                    place(value)
                  | Some(change) =>
                    // A merge that changes nothing would send the refused
                    // write again at each heartbeat, for the same answer.
                    let rebased =
                      merged(change, value) &&
                      switch change {
                      | Created({edited}) | Updated({edited}) => !resent(entry, edited)
                      | Removed(_) | Clean(_) => true
                      }
                    if rebased {
                      let (next, edited) = switch change {
                      | Created({edited})
                      | Updated({edited}) => (Updated({base: value, edited}), edited)
                      | Removed({base}) => (Removed({base: base}), base)
                      | Clean({value}) => (Clean({value: value}), value)
                      }
                      entry.change = Some(next)
                      switch next {
                      | Updated({edited}) => entry.op = Upsert({value: edited})
                      | _ => ()
                      }
                      persistOp(entry)

                      // Still pending: the heartbeat pushes the rebased value.
                      // Retrying here would let a server that keeps
                      // conflicting spin the outbox.
                      entry.flight = false
                      place(edited)
                    } else {
                      confirmed(entry)
                      addRejection(~seq=entry.seq, conflict(change, value))
                      place(value)
                    }
                  }
                | None => ()
                }
              }
            },
            reject: (rid, message, ~kind=Refused) => {
              if !settled.contents {
                switch findAny(rid) {
                | Some(entry) =>
                  answered->Array.push(entry)
                  Tilia.batch(() => revert(entry, message, kind))
                | None => ()
                }
              }
            },
            retry: () => {
              if !settled.contents {
                settled := true
                batch->Array.forEach(entry =>
                  if waiting(entry) {
                    entry.flight = false
                  }
                )
              }
            },
            fail: message => {
              if !settled.contents {
                settled := true
                // Write order: a cascade is refused cause-first, so working
                // down `status.rejected` retries the cause before the
                // consequence.
                Tilia.batch(() =>
                  batch->Array.forEach(entry =>
                    if waiting(entry) {
                      revert(entry, message, Refused)
                    }
                  )
                )
              }
            },
          },
        )
      }
    }

  let enqueue = (change, op: op<'a>) => {
    let entry = switch pending(opId(op)) {
    | Some(current) =>
      let entry = {seq: current.seq, op, change, flight: false}
      let i = outbox->Array.indexOf(current)
      outbox->Array.splice(~start=i, ~remove=1, ~insert=[entry])
      entry
    | None =>
      let seq = Math.max(now(), nextSeq.contents)
      nextSeq := seq +. 1.0
      let entry = {seq, op, change, flight: false}
      outbox->Array.push(entry)
      entry
    }
    persistOp(entry)
    syncPending()
    pushPending()
  }

  // Join or un-join optimistic upserts on every in-memory query.
  let upsert = value => {
    // The outbox holds the row the engine shows, not the object it was made
    // from: a merge writes to it, and a view has to be told.
    let value = Tilia.tilia(value)
    let vid = id(value)
    // A new write on an id speaks for it: whatever was refused is history.
    dropRejection(vid)->ignore
    let change = switch pending(vid) {
    | Some({change: Some(Created(_))}) => Created({edited: value})
    | Some({change: Some(Updated({base}))})
    | Some({change: Some(Removed({base}))}) =>
      Updated({base, edited: value})
    | Some({change: Some(Clean({value: base}))}) => Updated({base, edited: value})
    | Some({change: None}) => Created({edited: value})
    | None =>
      switch binding.item(vid) {
      | Some(base) => Updated({base, edited: value})
      | None => Created({edited: value})
      }
    }
    binding.place(value)
    if !joinRegistry(value) {
      // A synthetic record keeps an otherwise unreferenced row reachable.
      let record = {key: syntheticPrefix ++ vid, query: Undefined, ids: [vid], lastSeen: now()}
      registry->Dict.set(record.key, record)
      persistRecord(record)
    }
    putRow(value)
    enqueue(Some(change), Upsert({value: value}))
  }

  // Remove optimistically from memory, loaded query records, and local storage.
  let remove = rid => {
    dropRejection(rid)->ignore
    switch pending(rid) {
    | Some(entry) =>
      switch entry.change {
      | Some(Created(_)) if !entry.flight =>
        confirmed(entry)
        forget(rid)
      | Some(Created(_))
      | None =>
        forget(rid)
        enqueue(None, Remove({id: rid}))
      | Some(Updated({base}))
      | Some(Clean({value: base})) =>
        forget(rid)
        enqueue(Some(Removed({base: base})), Remove({id: rid}))
      | Some(Removed(_)) => ()
      }
    | None =>
      let change = switch binding.item(rid) {
      | Some(base) => Some(Removed({base: base}))
      | None => None
      }
      forget(rid)
      enqueue(change, Remove({id: rid}))
    }
  }

  // Server truth for one row, joined like an upsert. The row stays in RAM
  // only while some in-memory query matches it, and is persisted only while
  // some query record lists it. Freshness is untouched: fresh / refresh
  // scheduling stay owned by the per-query read channel.
  let receiveChanged = values =>
    values->Array.forEach(value => {
      let value = reconcile(value)
      let vid = id(value)
      switch pending(vid) {
      | Some({op: Remove(_)}) => forget(vid)
      | _ =>
        binding.changed([value])

        // Local storage keeps a copy only while some record lists the row.
        if joinRegistry(value) {
          putRow(value)
        }
      }
    })

  let receiveRemoved = ids =>
    Tilia.batch(() =>
      ids->Array.forEach(rid => {
        switch pending(rid) {
        | Some(entry) =>
          let change = entry.change
          confirmed(entry)
          switch change {
          | Some(Created({edited})) =>
            addRejection(~seq=entry.seq, CreateConflict({edited: edited}))
          | Some(Updated({base, edited})) =>
            addRejection(~seq=entry.seq, UpdateConflict({base, edited}))
          | Some(Removed(_))
          | Some(Clean(_))
          | None => ()
          }
        | None => ()
        }
        forget(rid)
      })
    )

  // Boot: the outbox, oldest first, replayed if online.
  persist.get(~tag=outboxTag, ~set=values => {
    values->Array.forEach(value =>
      switch parseOp(value) {
      | Value(entry) =>
        // As in `upsert`: a view has to see what a merge writes.
        switch entry.change {
        | Some(Created({edited})) =>
          entry.change = Some(Created({edited: Tilia.tilia(edited)}))
        | Some(Updated({base, edited})) =>
          entry.change = Some(Updated({base, edited: Tilia.tilia(edited)}))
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
    values->Array.forEach(value =>
      switch parseRejection(value) {
      | Value({seq, rejection}) => insertRejection(~seq, rejection)
      | Null | Undefined => ()
      }
    )
  )

  // B+C · one find, both tiers, in the order the engine assumes: what is
  // already held answers first, and the remote answers over it. The store
  // owns which tiers exist; the engine only reads the claims.
  let findQuery = (query, channel: Channel.find<'a>) => {
    let k = key(query)
    let t = now()
    held->Dict.set(k, query)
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

    // Remote truth, reconciled against what is queued before anyone sees it.
    let received = values => {
      let values = applyPending(query, values->Array.map(reconcile))
      values->Array.forEach(putRow)
      recordSeen(k, query, Fresh, values->Array.map(id))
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
    let answer = (record: queryRecord<'query>) =>
      persist.get(~tag=rowTag, ~keys=record.ids, ~set=values => {
        let rows = decodeRows(values)
        recordSeen(k, query, Local, rows->Array.map(id))
        channel.local(rows)
      })

    let unregistered = () =>
      switch lookup {
      | Some(lookup) =>
        lookup(
          query,
          {
            // A partial answer never records a query result: it was not one.
            partial: values => channel.partial(values),
            local: values => {
              recordSeen(k, query, Local, values->Array.map(id))
              channel.local(values)
            },
          },
        )
      | None =>
        persist.get(~tag=rowTag, ~set=values =>
          channel.partial(decodeRows(values)->Array.filter(row => matches(query, row)))
        )
      }

    switch registry->Dict.get(k) {
    | Value(record) => answer(record)
    | Null | Undefined =>
      // The mirror is a cache of the keyspace, not a snapshot taken at boot:
      // a record an earlier session left behind is still a record.
      persist.get(~tag=queryTag, ~keys=[k], ~set=values =>
        switch values->Arr.at(0) {
        | Value(value) =>
          switch parseRecord(value) {
          | Value(record) =>
            registry->Dict.set(k, record)
            answer(record)
          | Null | Undefined => unregistered()
          }
        | Null | Undefined => unregistered()
        }
      )
    }

    if remote.online.value {
      remote.fetch(
        query,
        {
          fresh: values => channel.fresh(received(values)),
          live: values => channel.live(received(values)),
          fail: channel.fail,
          end: channel.end,
          finally: channel.finally,
        },
      )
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

  let lastPurgeAt = ref(Float.Constants.negativeInfinity)

  let purgeLocal = t =>
    persist.get(~tag=queryTag, ~set=values => {
      // Merge only persisted queries absent from the write-through mirror.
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
      // Adopt homeless rows: a matching real query replaces the synthetic root.
      registry
      ->Dict.keys
      ->Array.filter(rkey => rkey->String.startsWith(syntheticPrefix))
      ->Array.forEach(rkey => {
        let rid = rkey->String.slice(~start=syntheticPrefix->String.length)
        switch binding.item(rid) {
        | None => () // Value unknown (earlier session): keep the synthetic root.
        | Some(value) =>
          let adopted = ref(false)
          registry->Dict.forEach(
            record =>
              switch record.query {
              | Value(query) if matches(query, value) =>
                if !(record.ids->Array.includes(rid)) {
                  record.ids = record.ids->Array.concat([rid])
                  persistRecord(record)
                }
                adopted := true
              | _ => ()
              },
          )
          if adopted.contents {
            registry->Dict.delete(rkey)
            persist.set(~tag=queryTag, ~key=rkey, None)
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
      // Mark and sweep: a row stays only while some record lists it. The keys
      // are the ids, so nothing has to be read to know what is there.
      persist.keys(~tag=rowTag, ~set=allIds => {
        let marked = Set.make()
        registry->Dict.forEach(record => record.ids->Array.forEach(id => marked->Set.add(id)))
        // Pending ops root their rows because they replay after restart.
        outbox->Array.forEach(entry => marked->Set.add(opId(entry.op)))
        // So do rejections: they wait on a decision that may outlive any query.
        status.rejected->Array.forEach(rejection => marked->Set.add(rejectionId(rejection)))
        allIds->Array.forEach(
          id =>
            if !(marked->Set.has(id)) {
              dropRow(id)
            },
        )
      })
    })

  // B+C · the store's half of the heartbeat, run after the engine's.
  let storeTick = t => {
    // Retry transient push failures. `channel.retry()` only frees the ops; the
    // heartbeat is what decides to try again, so an app that is online and
    // idle still drains its outbox. Ops already in flight are skipped, so the
    // rate is bounded by the tick rate.
    pushPending()
    if t > lastPurgeAt.contents + expiry.local / 8.0 {
      lastPurgeAt := t
      purgeLocal(t)
    }
  }

  (
    {
      online: remote.online,
      find: findQuery,
      forget: forgetQuery,
      tick: () => storeTick(now()),
      dispose: () => clearOnlineStore(),
    },
    {
      upsert,
      remove,
      receive: {changed: receiveChanged, removed: receiveRemoved},
      status,
      retry,
      discard,
    },
  )
}
