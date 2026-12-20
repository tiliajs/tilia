open EpureVitest
open MakeWorld

type queryRecord = {ids: array<string>}
type rejectionRecord = {
  kind: string,
  id: string,
  base: string,
  edited: string,
  message: string,
}
type conflictSide = {side: string, english: string, translation: string, seen: string}
type mergeRecord = {
  context: string,
  id: string,
  base: string,
  edited: string,
  remote: string,
}

@scope("JSON") @val external parseRecord: string => queryRecord = "parse"
let stripRemote: string => string = %raw(`
function stripRemote(value) {
  const entry = JSON.parse(value);
  delete entry.rejection.remote;
  return JSON.stringify(entry);
}`)
let stripKind: string => string = %raw(`
function stripKind(value) {
  const entry = JSON.parse(value);
  delete entry.rejection.kind;
  return JSON.stringify(entry);
}`)

// Runs fn without its logs and drops its errors, like an app that goes on. An
// answer of the remote comes in a promise: its error has no handler.
let survive: (unit => unit) => promise<unit> = %raw(`async fn => {
  const error = console.error;
  const handlers = process.listeners("unhandledRejection");
  const ignore = () => {};
  console.error = ignore;
  process.removeAllListeners("unhandledRejection").on("unhandledRejection", ignore);
  try { fn() } catch {}
  await new Promise((resolve) => setTimeout(resolve, 0));
  process.off("unhandledRejection", ignore);
  handlers.forEach((handler) => process.on("unhandledRejection", handler));
  console.error = error;
}`)

// Table cells arrive as strings. `version` is a number on the server, so a
// row crossing into or out of it has to be converted.
@val external asFloat: 'a => float = "Number"

// Step definitions for TiliaQuery.feature. The `given` builds the world —
// simulated remote (Papabase behind a Network), local store (Dexme) and the
// app — then each step drives or observes it the way a real app would.
//
// Timing: @epure/vitest awaits every step, and the clock/tick steps end on a
// macrotask (`settled`), so every pending local (Dexme) answer lands
// between two steps. Remote responses are held by the Network and only
// arrive when a `time passes` step flushes it.
let numericVersion = (card: card) =>
  switch card.version {
  | Some(version) => {...card, version: asFloat(version)}
  | None => card
  }

given1("an {string} training app", ({step}, status: string) => {
  let (online_, setOnline) = Tilia.signal(status === "online")
  let (now_, setNow) = Tilia.signal(0.0)
  let network = Network.make()
  let papabase = Papabase.make(network)
  let dexme = Dexme.make()
  let disk = Disk.make()
  let index = Disk.make()
  let live = Live.make(network)
  let push = Push.make()
  let rules = Rules.make()
  let merge = Merge.make()
  // Failures the read site is never told about, because it still had
  // something to show.
  let errors: ref<array<(query, string)>> = ref([])
  let onError = (~query, ~message) => errors := errors.contents->Array.concat([(query, message)])
  // Two handles now: the query object, and whatever the store offers beside
  // it. Refs so "I restart the app" can rebuild both on the same stores.
  let indexed = ref(false)
  let certain = ref(true)
  let merging = ref(Recorded)
  let (cards_, store_) = make(
    ~dexme,
    ~disk,
    ~live,
    ~push,
    ~rules,
    ~merge,
    ~onError,
    papabase,
    () => now_.value,
    online_,
  )
  let cards = ref(cards_)
  let store = ref(store_)
  let view: ref<TiliaQuery.loadable<array<card>>> = ref(TiliaQuery.Loading)
  let single: ref<TiliaQuery.loadable<card>> = ref(TiliaQuery.Loading)
  let painted: ref<array<string>> = ref([])
  let closeDeck: ref<unit => unit> = ref(() => ())
  // Which binding the "I should see" steps read: the deck list or the one card.
  let opened = ref(#deck)

  step("a set of language cards on a remote", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )

  // Write straight to the server, behind the app's back: the app only sees
  // this after a refresh.
  step("the remote is updated with", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )

  step("the subscription changes", (table: array<array<string>>) =>
    store.contents.receive.changed(toRecords(table))
  )

  step("the subscription removes {string}", (id: string) => store.contents.receive.removed([id]))

  // Delete straight on the server: the local copy lingers until the purge
  // sweeps it.
  step("the remote removes {string}", (id: string) => papabase.remove(id)->ignore)

  // Dexme answers on the microtask queue, sometimes through several chained
  // promises (the purge: kv read, then row enumeration, then removes).
  // Waiting one macrotask drains the whole queue, so every pending local
  // answer has landed before the next step runs.
  let settled = () => Promise.make((resolve, _) => setTimeout(() => resolve(), 0)->ignore)
  let query = (~seen=None, deck: string): query => {
    deck: deck->String.toLowerCase,
    seen,
  }

  // Advance the clock and deliver every pending network response.
  let advanceClock = (ms: float) => {
    setNow(now_.value + ms)
    network.flush()
    settled()
  }

  step("time passes", () => advanceClock(1.0))
  step("{number} minutes pass", (minutes: float) => advanceClock(minutes * 60.0 * 1000.0))
  step("{number} seconds pass", (seconds: float) => advanceClock(seconds * 1000.0))
  step("{number} days pass", (days: float) => advanceClock(days * 86_400_000.0))
  step("tick is called", () => {
    cards.contents.tick()
    settled()
  })

  // A restart: the engine instance is torn down and rebuilt on the same
  // local and remote stores, like the app coming back after a reload.
  let restart = () => {
    cards.contents.dispose()
    let (next, nextStore) = make(
      ~dexme,
      ~disk,
      ~indexed=indexed.contents,
      ~index,
      ~certain=certain.contents,
      ~live,
      ~push,
      ~rules,
      ~merge,
      ~merging=merging.contents,
      ~onError,
      papabase,
      () => now_.value,
      online_,
    )
    cards := next
    store := nextStore
    // Boot reloads the outbox from the kv, answering on the microtask queue.
    settled()
  }

  step("I restart the app", restart)

  step("the app gives no merge", () => {
    merging := Default
    restart()
  })

  step("the app merges by member and ignores {string}", (member: string) => {
    merging := Ignoring([member])
    restart()
  })

  // Rule 17: the app comes back on a store whose replay is synchronous, so
  // the rows are in the engine before anything can ask for them. That store
  // offers nothing beside the query object, so `store` keeps pointing at the
  // one that went away — no step in this scenario writes.
  step("the store replays its outbox during construction", (table: array<array<string>>) => {
    cards.contents.dispose()
    cards := makeSync(toRecords(table), () => now_.value, online_)
  })

  step("deck {string} is in local db", (deck: string) => {
    let (app, _) = make(~dexme, papabase, () => now_.value, online_)
    let close = Tilia.observe(() => app.array(query(deck))->ignore)
    network.flush()
    settled()->Promise.thenResolve(
      () => {
        close()
        app.dispose()
      },
    )
  })

  step("I go {string}", (status: string) => setOnline(status === "online"))

  step("the remote is failing with {string}", (message: string) => papabase._failing(Some(message)))

  step("the remote recovers", () => papabase._failing(None))

  step("the remote push is unavailable", () => push.unavailable = true)

  step("the remote push recovers", () => {
    push.unavailable = false
    rules.transientFrom = None
  })

  // The server holds this row and answers `conflict` for that id: the write
  // is not refused, it is out of date.
  step("the remote conflicts {string} with", (id: string, table: array<array<string>>) => {
    let row = numericVersion(toRecords(table)->Array.getUnsafe(0))
    papabase._put(row)
    rules.conflicts->Dict.set(id, row)
  })

  step("the remote rejects {string} with {string}", (id: string, message: string) =>
    rules.rejects->Dict.set(id, (message, TiliaQuery.Refused))
  )

  step("the remote rejects {string} as invalid with {string}", (id: string, message: string) =>
    rules.rejects->Dict.set(id, (message, TiliaQuery.Invalid))
  )

  step("the remote stops rejecting {string}", (id: string) => rules.rejects->Dict.delete(id))

  step("the remote checks the version that a write started from", () =>
    rules.held = Some(id => papabase._select(card => card.id === id)->Array.get(0))
  )

  step("the remote writes into the base of a push", () => push.careless = true)

  let sentBase = id =>
    push.sent
    ->Dict.get(id)
    ->Option.getOrThrow(~message=`no push of "${id}"`)
    ->Rules.opBase

  step("the push of {string} should start from", (id: string, table: array<array<string>>) => {
    let expected: array<card> = toRecords(table)
    expect(sentBase(id)).toMatchObject(expected->Array.get(0))
  })

  step("the push of {string} should have no base", (id: string) => expect(sentBase(id)).toBe(None))

  step("the remote replies out of order", () => rules.reversed = true)

  step("the remote is transient from {string}", (id: string) => rules.transientFrom = Some(id))

  step("the remote fails the batch with {string} after {string}", (
    message: string,
    after: string,
  ) => rules.failAfter = Some((after, message)))

  step("the remote push should have been attempted {number} time(s)", (count: float) =>
    expect(push.attempts).toBe(count->Float.toInt)
  )

  step("push {number} should have {string}", (n: float, ids: string) =>
    expect(push.batches->Array.get(n->Float.toInt - 1)).toBe(Some(ids))
  )

  // Observe like a UI binding would: the callback re-runs whenever the
  // query result changes, keeping `view` in sync.
  let openDeck = query => {
    opened := #deck
    closeDeck :=
      Tilia.observe(() => {
        view := cards.contents.array(query)
        // Read inside the observer, like a view that renders each field.
        switch view.contents {
        | TiliaQuery.Loaded({data}) =>
          painted :=
            data->Array.map(card => `${card.id} ${card.english} ${card.translation} ${card.seen}`)
        | _ => ()
        }
      })
  }

  // The same binding over `one`, which selects the first row of a query.
  let openOne = query => {
    opened := #one
    closeDeck := Tilia.observe(() => single := cards.contents.one(query))
  }

  let noData = (reason: TiliaQuery.reason) =>
    switch opened.contents {
    | #deck => expect(view.contents).toMatchObject(TiliaQuery.NoData({reason: reason}))
    | #one => expect(single.contents).toMatchObject(TiliaQuery.NoData({reason: reason}))
    }

  // Opening ends when storage has answered. The store reads its keyspace to
  // find out what it holds for a query — a record, then the rows it lists —
  // so "immediately" is a drain of the microtask queue, not one tick of it.
  step("I open the {string} deck", (deck: string) => {
    openDeck(query(deck))
    settled()
  })

  step("I open one card from the {string} deck", (deck: string) => {
    openOne(query(deck))
    settled()
  })

  step("I open one card from the {string} deck filtered by seen {string}", (
    deck: string,
    seen: string,
  ) => {
    openOne(query(~seen=Some(seen), deck))
    settled()
  })

  step("I open the {string} deck filtered by seen {string}", (deck: string, seen: string) => {
    openDeck(query(~seen=Some(seen), deck))
    settled()
  })

  // Stop observing, like a UI unmount: the query is no longer "seen".
  step("I close the deck", () => closeDeck.contents())

  // What the last run of the observer read. `view` holds live rows, so it
  // cannot tell a row that changed from a view that was told.
  step("the screen should show {string}", (row: string) => expect(painted.contents).toContain(row))

  step("the screen should not show {string}", (row: string) =>
    expect(painted.contents->Array.includes(row)).toBe(false)
  )

  step("I should see loading", () =>
    switch opened.contents {
    | #deck => expect(view.contents).toMatchObject(TiliaQuery.Loading)
    | #one => expect(single.contents).toMatchObject(TiliaQuery.Loading)
    }
  )

  let claimOf = (name: string) =>
    switch name {
    | "partial" => TiliaQuery.Partial
    | "local" => TiliaQuery.Local
    | "fresh" => TiliaQuery.Fresh
    | other => throw(Invalid_argument(`unknown claim "${other}"`))
    }

  step("I should see no data because offline", () => noData(TiliaQuery.Offline))

  step("I should see no data because failed with {string}", (message: string) =>
    noData(TiliaQuery.Failed({message: message}))
  )

  step("I should see {string} loaded with data", (claim: string, table: array<array<string>>) => {
    let expected: array<card> = toRecords(table)
    expect(view.contents).toMatchObject(TiliaQuery.Loaded({claim: claimOf(claim), data: expected}))
  })

  step("I should see {string} loaded with no rows", (claim: string) => {
    expect(view.contents).toMatchObject(TiliaQuery.Loaded({claim: claimOf(claim), data: []}))
  })

  step("I should see the {string} card", (claim: string, table: array<array<string>>) => {
    let expected = toRecords(table)->Array.getUnsafe(0)
    expect(single.contents).toMatchObject(
      TiliaQuery.Loaded({claim: claimOf(claim), data: expected}),
    )
  })

  step("I should see no data because no {string} match", (claim: string) =>
    noData(TiliaQuery.NoMatch({claim: claimOf(claim)}))
  )

  // A reference an app holds on to, checked by identity: the row must stay
  // the same object across answers, whatever tier delivered them.
  let kept: ref<option<card>> = ref(None)

  step("I keep the visible card", () =>
    switch single.contents {
    | TiliaQuery.Loaded({data}) => kept := Some(data)
    | _ => throw(Invalid_argument("no visible card to keep"))
    }
  )

  step("the kept card should be the listed object", () => {
    let card = switch kept.contents {
    | Some(card) => card
    | None => throw(Invalid_argument("no card was kept"))
    }
    switch view.contents {
    | TiliaQuery.Loaded({data}) => expect(data->Array.some(row => row === card)).toBe(true)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }
  })

  // The rows the keyspace holds, read the way an inspection would: the store
  // keeps one entry per row, as JSON, under its own tag.
  let rowPrefix = DexmeKv.prefix(TiliaQuery.Store.rowTag)
  let storedRows = () =>
    dexme.entries._select(entry => entry.key->String.startsWith(rowPrefix))->Array.map(entry =>
      DexmeIndex.parseCard(entry.value)
    )

  // The entry as a version before remote snapshots wrote it.
  step("the stored rejection for {string} has no remote", (id: string) => {
    let key = DexmeKv.kvKey(~tag="rejection", ~key=id)
    dexme.entries._select(entry => entry.key === key)->Array.forEach(
      entry => dexme.entries.put({key, value: stripRemote(entry.value)})->ignore,
    )
  })

  // The entry as a version before kinds wrote it.
  step("the stored rejection for {string} has no kind", (id: string) => {
    let key = DexmeKv.kvKey(~tag="rejection", ~key=id)
    dexme.entries._select(entry => entry.key === key)->Array.forEach(
      entry => dexme.entries.put({key, value: stripKind(entry.value)})->ignore,
    )
  })

  step("the local store holds nothing", () => expect(storedRows()->Array.length).toBe(0))

  // A query the store has no record of: it can scan its rows, but it cannot
  // know whether the query has rows it has never seen.
  step("the query registry is empty", () =>
    dexme.entries._select(
      entry => entry.key->String.startsWith(DexmeKv.prefix("query")),
    )->Array.forEach(entry => dexme.entries.delete(entry.key)->ignore)
  )

  // A build without a worker: each tab has its own store over one storage, and
  // writes there what the remote answers.
  step("another tab stores", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(
      (card: card) =>
        DexmeKv.make(dexme).set(
          ~tag=TiliaQuery.Store.rowTag,
          ~key=card.id,
          JSON.stringifyAny(card),
        ),
    )
  )

  // Rebuilt with no keyspace of its own: the store falls back to memory,
  // which is not a second mode.
  step("the app has no persistence", () => {
    cards.contents.dispose()
    let (next, nextStore) = make(
      ~live,
      ~push,
      ~rules,
      ~merge,
      ~onError,
      papabase,
      () => now_.value,
      online_,
    )
    cards := next
    store := nextStore
  })

  // Rebuilt over a store described by what the server does when asked, not
  // by channels: the package owns the batching and the order.
  step("the app describes its backend by outcomes", () => {
    cards.contents.dispose()
    let (next, nextStore) = makeOutcomes(~dexme, ~disk, ~merge, papabase, () => now_.value, online_)
    cards := next
    store := nextStore
  })

  // Read at the next restart: a keyspace whose author also wrote `lookup`.
  step("the local store has an index", () => indexed := true)

  step("the local store has an index that certifies nothing", () => {
    indexed := true
    certain := false
  })

  step("onError should have received {string} for {string}", (message: string, deck: string) => {
    let expected = query(deck)
    expect(errors.contents->Array.some(((q, m)) => m === message && q == expected)).toBe(true)
  })

  step("onError should have received nothing", () => expect(errors.contents->Array.length).toBe(0))

  step("I upsert", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => store.contents.upsert(card))
  )

  let upsertAll = table =>
    toRecords(table)->Array.forEach(card => store.contents.upsert(card))

  step("I upsert in one transaction", (table: array<array<string>>) =>
    store.contents.transaction(() => upsertAll(table))
  )

  step("I upsert in a transaction in a transaction", (table: array<array<string>>) =>
    store.contents.transaction(() =>
      toRecords(table)->Array.forEach(
        card => store.contents.transaction(() => store.contents.upsert(card)),
      )
    )
  )

  step("I remove {string} and upsert in one transaction", (
    id: string,
    table: array<array<string>>,
  ) =>
    store.contents.transaction(() => {
      store.contents.remove(id)
      upsertAll(table)
    })
  )

  // What the app reads in the transaction, after its writes.
  let inside = ref([])
  step("I read the {string} deck in a transaction after I upsert", (
    deck: string,
    table: array<array<string>>,
  ) =>
    store.contents.transaction(() => {
      upsertAll(table)
      switch cards.contents.array(query(deck)) {
      | Loaded({data}) => inside := data->Array.map(card => card.id)
      | _ => ()
      }
    })
  )
  step("that read should have {string}", (id: string) => expect(inside.contents).toContain(id))

  let failing = act => expect(throwsItsOwn(store.contents.transaction, act)).toBe(true)
  step("a transaction throws after I upsert", (table: array<array<string>>) =>
    failing(() => upsertAll(table))
  )
  step("a transaction throws after I remove {string}", (id: string) =>
    failing(() => store.contents.remove(id))
  )

  // A view of the app that throws when its deck changes.
  let throwing = async (deck, act) => {
    let runs = ref(0)
    let close = Tilia.observe(() => {
      switch cards.contents.array(query(deck)) {
      | Loaded({data}) =>
        data->Array.forEach(card => expect(card.seen ++ card.english).toContain(card.english))
      | _ => ()
      }
      runs := runs.contents + 1
      if runs.contents > 1 {
        throw(Invalid_argument("the view throws"))
      }
    })
    await survive(act)
    expect(runs.contents).toBe(2)
    close()
  }

  step("a view of the {string} deck throws when I upsert", (
    deck: string,
    table: array<array<string>>,
  ) => throwing(deck, () => toRecords(table)->Array.forEach(card => store.contents.upsert(card))))

  step("a view of the {string} deck throws when I remove {string}", (deck: string, id: string) =>
    throwing(deck, () => store.contents.remove(id))
  )

  step("a view of the {string} deck throws when the subscription changes", (
    deck: string,
    table: array<array<string>>,
  ) => throwing(deck, () => store.contents.receive.changed(toRecords(table))))

  step("a view of the {string} deck throws when the remote answers", (deck: string) =>
    throwing(deck, network.flush)
  )

  let runs = ref(0)
  step("I count the runs of a view of the {string} deck", (deck: string) =>
    Tilia.observe(
      () => {
        switch cards.contents.array(query(deck)) {
        | Loaded({data}) => data->Array.forEach(card => expect(card.seen).toBe(card.seen))
        | _ => ()
        }
        runs := runs.contents + 1
      },
    )->ignore
  )

  step("the view should have run {number} time(s)", (count: float) =>
    expect(runs.contents->Int.toFloat).toBe(count)
  )

  // The row the list hands out, edited in place and then written.
  step("I edit the english of {string} in place to {string}", (id: string, english: string) =>
    switch view.contents {
    | TiliaQuery.Loaded({data}) =>
      let card =
        data->Array.find(card => card.id === id)->Option.getOrThrow(~message=`no card "${id}"`)
      card.english = english
      store.contents.upsert(card)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }
  )

  step("I remove {string}", (id: string) => store.contents.remove(id))

  step("status should have {number} pending", (count: float) =>
    expect(store.contents.status.pending).toBe(count->Float.toInt)
  )

  step("status should have {number} rejected", (count: float) =>
    expect(store.contents.status.rejected->Array.length).toBe(count->Float.toInt)
  )

  let rejectionId = (rejection: TiliaQuery.rejection<card>) =>
    switch rejection {
    | TiliaQuery.CreateConflict({edited})
    | TiliaQuery.CreateFailed({edited}) =>
      edited.id
    | TiliaQuery.UpdateConflict({edited})
    | TiliaQuery.UpdateFailed({edited}) =>
      edited.id
    | TiliaQuery.RemoveConflict({base})
    | TiliaQuery.RemoveFailed({base}) =>
      base.id
    }

  let findRejection = (id: string) =>
    store.contents.status.rejected
    ->Array.find(rejection => rejectionId(rejection) === id)
    ->Option.getOrThrow(~message=`no rejection for "${id}"`)

  step("status should have rejection", (table: array<array<string>>) => {
    let actual: array<rejectionRecord> = store.contents.status.rejected->Array.map(
      rejection =>
        switch rejection {
        | TiliaQuery.CreateConflict({edited}) => {
            kind: "create conflict",
            id: edited.id,
            base: "",
            edited: edited.seen,
            message: "",
          }
        | TiliaQuery.CreateFailed({edited, message}) => {
            kind: "create failed",
            id: edited.id,
            base: "",
            edited: edited.seen,
            message,
          }
        | TiliaQuery.UpdateConflict({base, edited}) => {
            kind: "update conflict",
            id: edited.id,
            base: base.seen,
            edited: edited.seen,
            message: "",
          }
        | TiliaQuery.UpdateFailed({base, edited, message}) => {
            kind: "update failed",
            id: edited.id,
            base: base.seen,
            edited: edited.seen,
            message,
          }
        | TiliaQuery.RemoveConflict({base}) => {
            kind: "remove conflict",
            id: base.id,
            base: base.seen,
            edited: "",
            message: "",
          }
        | TiliaQuery.RemoveFailed({base, message}) => {
            kind: "remove failed",
            id: base.id,
            base: base.seen,
            edited: "",
            message,
          }
        },
    )
    let expected: array<rejectionRecord> = toRecords(table)
    expect(actual).toEqual(expected)
  })

  let sides = (id: string): array<(string, option<card>)> =>
    switch findRejection(id) {
    | TiliaQuery.CreateConflict({edited, ?remote}) => [("edited", Some(edited)), ("remote", remote)]
    | TiliaQuery.UpdateConflict({base, edited, ?remote}) => [
        ("base", Some(base)),
        ("edited", Some(edited)),
        ("remote", remote),
      ]
    | TiliaQuery.RemoveConflict({base, ?remote}) => [("base", Some(base)), ("remote", remote)]
    | _ => throw(Invalid_argument(`the rejection for "${id}" is not a conflict`))
    }

  step("the conflict for {string} should hold", (id: string, table: array<array<string>>) => {
    let actual: array<conflictSide> =
      sides(id)->Array.filterMap(
        ((side, card)) =>
          card->Option.map(
            ({english, translation, seen}): conflictSide => {side, english, translation, seen},
          ),
      )
    let expected: array<conflictSide> = toRecords(table)
    expect(actual).toEqual(expected)
  })

  // Kept after the retry, the way an application holding the record does.
  let retried: ref<option<TiliaQuery.rejection<card>>> = ref(None)

  step("I retry the rejection for {string}", (id: string) => {
    let rejection = findRejection(id)
    retried := Some(rejection)
    store.contents.retry(rejection)
  })

  step("a transaction throws after I retry the rejection for {string}", (id: string) =>
    failing(() => store.contents.retry(findRejection(id)))
  )

  step("the retried rejection should still show english {string}", (english: string) => {
    let rejection = retried.contents->Option.getOrThrow(~message="no rejection was retried")
    let card = switch rejection {
    | TiliaQuery.CreateConflict({edited})
    | TiliaQuery.CreateFailed({edited})
    | TiliaQuery.UpdateConflict({edited})
    | TiliaQuery.UpdateFailed({edited}) => edited
    | TiliaQuery.RemoveConflict({base})
    | TiliaQuery.RemoveFailed({base}) => base
    }
    expect(card.english).toBe(english)
  })

  step("the rejection for {string} should be {string}", (id: string, expected: string) => {
    let kind = switch findRejection(id) {
    | TiliaQuery.CreateFailed({kind})
    | TiliaQuery.UpdateFailed({kind})
    | TiliaQuery.RemoveFailed({kind}) =>
      (kind :> string)
    | _ => "conflict"
    }
    expect(kind).toBe(expected)
  })

  step("I discard the rejection for {string}", (id: string) =>
    store.contents.discard(findRejection(id))
  )

  let holes = ref(0)
  let redraws = ref(0)
  step("I watch the rejections", () =>
    Tilia.observe(
      () => {
        let list = store.contents.status.rejected
        redraws := redraws.contents + 1
        let ids = Set.make()
        for i in 0 to list->Array.length - 1 {
          list->Array.get(i)->Option.forEach(rejection => ids->Set.add(rejectionId(rejection)))
        }

        // A row missing, or the same one twice.
        if ids->Set.size !== list->Array.length {
          holes := holes.contents + 1
        }
      },
    )->ignore
  )
  step("every list of rejections seen should be whole", () => {
    expect(redraws.contents).toBeGreaterThan(1.0)
    expect(holes.contents).toBe(0)
  })

  step("merge calls are cleared", () =>
    merge.calls->Array.splice(~start=0, ~remove=merge.calls->Array.length, ~insert=[])->ignore
  )

  step("the merge rejects remote values", () => merge.accepted = false)

  step("merge should have received", (table: array<array<string>>) => {
    let actual: array<mergeRecord> = merge.calls->Array.map(
      call =>
        switch call.change {
        | TiliaQuery.Clean({value: card}) => {
            context: "clean",
            id: card.id,
            base: card.seen,
            edited: "",
            remote: call.remote.seen,
          }
        | TiliaQuery.Created({edited}) => {
            context: "created",
            id: edited.id,
            base: "",
            edited: edited.seen,
            remote: call.remote.seen,
          }
        | TiliaQuery.Updated({base, edited}) => {
            context: "updated",
            id: edited.id,
            base: base.seen,
            edited: edited.seen,
            remote: call.remote.seen,
          }
        | TiliaQuery.Removed({base}) => {
            context: "removed",
            id: base.id,
            base: base.seen,
            edited: "",
            remote: call.remote.seen,
          }
        },
    )
    let expected: array<mergeRecord> = toRecords(table)
    expect(actual).toEqual(expected)
  })

  step("remote should not have {string}", (id: string) => {
    expect(papabase._select(c => c.id === id)->Array.length).toBe(0)
  })

  // `_select` looks straight inside the simulated stores — test-only
  // inspection, this is not something an adaptor can or should do.
  step("remote should have", (table: array<array<string>>) =>
    toRecords(table)
    ->Array.map(numericVersion)
    ->Array.forEach(
      (card: card) => {
        let found =
          papabase._select(c => c.id === card.id)
          ->Array.get(0)
          ->Option.getOrThrow(~message=`remote has no card "${card.id}"`)
        expect(found).toMatchObject(card)
      },
    )
  )

  step("local should not have {string}", (id: string) => {
    expect(storedRows()->Array.filter(c => c.id === id)->Array.length).toBe(0)
  })

  step("local should have", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(
      (card: card) => {
        let found =
          storedRows()
          ->Array.find(c => c.id === card.id)
          ->Option.getOrThrow(~message=`local has no card "${card.id}"`)
        expect(found).toMatchObject(card)
      },
    )
  )

  let expectLocal = (deck, table) => {
    let ids = toRecords(table)->Array.map(row => row.id)
    let key = DexmeKv.kvKey(~tag="query", ~key=TiliaQuery.sortedStringify(query(deck)))
    let entry =
      dexme.entries._select(entry => entry.key === key)
      ->Array.get(0)
      ->Option.getOrThrow(~message=`local has no query for "${deck}"`)
    expect(parseRecord(entry.value).ids).toEqual(ids)
  }

  step("local query {string} should have ids", expectLocal)

  step("status rejections should be in order", (table: array<array<string>>) => {
    let expected =
      table
      ->Array.slice(~start=1, ~end=table->Array.length)
      ->Array.map(row => row->Array.getUnsafe(0))
    expect(store.contents.status.rejected->Array.map(rejectionId)).toEqual(expected)
  })

  step("query {string} should be dropped from memory", (deck: string) => {
    let key = TiliaQuery.sortedStringify(query(deck))
    let canopy = cards.contents._canopy()
    expect(canopy.live->Array.includes(key) || canopy.idle->Array.includes(key)).toBe(false)
  })

  // ================ Live source controls
  // The scenario plays the subscription source, driving the channel handles
  // the `Live` instrumentation keeps.

  let liveChannel = () => live.channel->Option.getOrThrow(~message="no fetch happened yet")
  let supersededChannel = () =>
    live.superseded->Option.getOrThrow(~message="no fetch was superseded yet")

  step("the remote supports live queries", () => live.enabled = true)

  step("the live source ends during fetch", () => live.endsInFetch = true)

  step("the live source delivers", (table: array<array<string>>) => {
    let values: array<card> = toRecords(table)
    liveChannel().live(values)
  })

  step("the live source fails with {string}", (message: string) => liveChannel().fail(message))

  step("the live source ends", () => liveChannel().end())

  step("the superseded fetch delivers", (table: array<array<string>>) => {
    let values: array<card> = toRecords(table)
    supersededChannel().fresh(values)
  })

  step("the superseded fetch fails with {string}", (message: string) =>
    supersededChannel().fail(message)
  )

  step("the source teardown should have run {number} time(s)", (count: float) =>
    expect(live.cleanups).toBe(count->Float.toInt)
  )

  step("the remote fetch should have run {number} time(s)", (count: float) =>
    expect(live.fetches).toBe(count->Float.toInt)
  )

  step("I dispose the app", () => cards.contents.dispose())

  // ================ Clear

  step("every transaction aborts", () => disk.aborted = true)
  step("transactions succeed again", () => disk.aborted = false)

  step("the reads of local storage are held", () => disk.held = Some([]))

  let answer = async (count, disk: Disk.t) => {
    let held = disk.held->Option.getOrThrow(~message="no read is held")
    for _ in 1 to count {
      (held->Array.shift->Option.getOrThrow(~message="no read is held"))()
      await settled()
    }
  }
  step("the next {number} reads of local storage answer", (count: float) =>
    answer(count->Float.toInt, disk)
  )
  let release = async (disk: Disk.t) => {
    while disk.held->Option.mapOr(0, Array.length) > 0 {
      await answer(1, disk)
    }
    disk.held = None
  }
  step("the reads of local storage answer", () => release(disk))

  step("the answers of the index are held", () => index.held = Some([]))
  step("the index answers", () => release(index))

  let cleared = ref("not asked")
  step("I clear the store", () => {
    cleared := "running"
    store.contents.clear()
    ->Promise.thenResolve(() => cleared := "over")
    ->Promise.catch(async _ => cleared := "failed")
    ->ignore
    settled()
  })
  step("a view of the {string} deck throws when I clear the store", (deck: string) =>
    throwing(deck, () =>
      store.contents.clear()
      ->Promise.thenResolve(() => cleared := "over")
      ->Promise.catch(async _ => cleared := "failed")
      ->ignore
    )
  )
  step("the clear should not be over", () => expect(cleared.contents).toBe("running"))
  step("the clear should be over", () => expect(cleared.contents).toBe("over"))
  step("the clear should have failed", () => expect(cleared.contents).toBe("failed"))

  // The era stays: it is how the store knows that its deletes are kept.
  step("local storage should be empty", () =>
    expect(
      dexme.entries._select(
        entry => !(entry.key->String.startsWith(DexmeKv.prefix("era"))),
      )->Array.map(entry => entry.key),
    ).toEqual([])
  )
})
