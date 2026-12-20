open EpureVitest

type entry = {key: string, value: string}
type keyRow = {key: string}

// Step definitions for IndexedDb.feature. The keyspace answers through a
// callback, so a read step returns the promise of its answer and @epure/vitest
// waits for it: no counting of ticks, and a read that never answers fails by
// timing out rather than by passing.
given("a keyspace", ({step}) => {
  let control = ref(None)
  let errors: ref<array<JsError.t>> = ref([])

  let build = (~failOpen=false, ~present=true, ()) => {
    if present {
      control := Some(FakeIndexedDb.make(~failOpen, ()))
    } else {
      control := None
      FakeIndexedDb.uninstall()
    }
    TiliaQueryIndexedDb.make({
      name: "cards",
      onError: error => errors := errors.contents->Array.concat([error]),
    })
  }

  let kv = ref(build())
  let fake = () => control.contents->Option.getOrThrow(~message="no fake database")
  let settled = () => Promise.make((resolve, _) => setTimeout(() => resolve(), 0)->ignore)

  let read = (~tag, ~keys=?) =>
    Promise.make((resolve, _) => kv.contents.get(~tag, ~keys?, ~set=values => resolve(values)))
  let list = tag => Promise.make((resolve, _) => kv.contents.keys(~tag, ~set=keys => resolve(keys)))

  step("the database cannot open", () => kv := build(~failOpen=true, ()))

  step("there is no IndexedDB at all", () => kv := build(~present=false, ()))

  step("the database has opened", () => settled())

  step("time passes", () => settled())

  step("I write under {string}", (tag: string, table: array<array<string>>) =>
    toRecords(table)->Array.forEach(
      (entry: entry) => kv.contents.set(~tag, ~key=entry.key, Some(entry.value)),
    )
  )

  step("I write {number} rows under {string}", (count: float, tag: string) =>
    Array.make(~length=count->Float.toInt, 0)->Array.forEachWithIndex(
      (_, index) =>
        kv.contents.set(~tag, ~key=`id-${index->Int.toString}`, Some(index->Int.toString)),
    )
  )

  // Another worker, with a keyspace of its own over the same database.
  let robbed = ref(0)
  let other: ref<option<TiliaQuery.Store.Kv.t>> = ref(None)
  let own = (kv: TiliaQuery.Store.Kv.t, lost) => (kv.own->Option.getOrThrow)(lost)
  step("the keyspace takes the storage", () =>
    own(kv.contents, () => robbed := robbed.contents + 1)
  )
  step("another keyspace takes the storage", () => {
    let kv = TiliaQueryIndexedDb.make({name: "cards"})
    other := Some(kv)
    own(kv, () => throw(Invalid_argument("the new owner lost the storage")))
    settled()
  })
  step("the other keyspace writes {string} under {string}", (key: string, tag: string) => {
    (other.contents->Option.getOrThrow).set(~tag, ~key, Some(key))
    settled()
  })
  step("the keyspace should have been told that it lost the storage", () =>
    expect(robbed.contents).toBe(1)
  )

  step("I delete {string} under {string}", (key: string, tag: string) =>
    kv.contents.set(~tag, ~key, None)
  )

  step("transactions are counted from now", () => {
    fake().transactions = 0
    fake().writes = 0
  })

  step("the browser closes the database", () => fake().closed = true)

  step("every transaction aborts", () => fake().failing = true)

  step("transactions succeed again", () => fake().failing = false)

  step("{number} transaction(s) should have been used", (count: float) =>
    expect(fake().transactions).toBe(count->Float.toInt)
  )

  let expectValues = (values, table: array<array<string>>) =>
    expect(values).toEqual(toRecords(table)->Array.map((entry: entry) => entry.value))

  step("reading {string} should answer", (tag: string, table) =>
    read(~tag)->Promise.thenResolve(values => expectValues(values, table))
  )

  step("reading {string} for {string} should answer", (tag: string, keys: string, table) =>
    read(~tag, ~keys=keys->String.split(", "))->Promise.thenResolve(
      values => expectValues(values, table),
    )
  )

  // Written and read in one step, with no boundary between them for the
  // scheduled flush to slip through: this is the read doing the flushing.
  step("writing {string} under {string} and reading it back at once should answer {string}", (
    key: string,
    tag: string,
    expected: string,
  ) => {
    kv.contents.set(~tag, ~key, Some(expected))
    read(~tag, ~keys=[key])->Promise.thenResolve(values => expect(values).toEqual([expected]))
  })

  step("reading {string} should answer nothing", (tag: string) =>
    read(~tag)->Promise.thenResolve(values => expect(values).toEqual([]))
  )

  step("reading {string} for {string} should answer nothing", (tag: string, keys: string) =>
    read(~tag, ~keys=keys->String.split(", "))->Promise.thenResolve(
      values => expect(values).toEqual([]),
    )
  )

  step("listing {string} should answer", (tag: string, table: array<array<string>>) =>
    list(tag)->Promise.thenResolve(
      keys => expect(keys).toEqual(toRecords(table)->Array.map((entry: keyRow) => entry.key)),
    )
  )

  step("listing {string} should answer nothing", (tag: string) =>
    list(tag)->Promise.thenResolve(keys => expect(keys).toEqual([]))
  )

  step("listing {string} should have {number} keys", (tag: string, count: float) =>
    list(tag)->Promise.thenResolve(keys => expect(keys->Array.length).toBe(count->Float.toInt))
  )

  // The read goes out while the database is still opening; the answer is
  // kept for the step that asks about it.
  let early: ref<option<promise<array<string>>>> = ref(None)

  step("I read {string} without waiting for the database", (tag: string) =>
    early := Some(read(~tag))
  )

  step("the read should have answered", (table: array<array<string>>) =>
    early.contents
    ->Option.getOrThrow(~message="no early read")
    ->Promise.thenResolve(values => expectValues(values, table))
  )

  let cleared = ref("not asked")
  step("a store over this keyspace is cleared", () => {
    let (_, store) = TiliaQuery.make({
      id: entry => entry.key,
      matches: (_: string, _) => true,
      store: TiliaQuery.Store.make({
        online: fst(Tilia.signal(false)),
        find: (_, _) => (),
        upsert: (_, _) => (),
        remove: (_, _) => (),
        persist: kv.contents,
      }),
    })
    store.clear()
    ->Promise.thenResolve(() => cleared := "over")
    ->Promise.catch(async _ => cleared := "failed")
  })
  step("the clear should be over", () => expect(cleared.contents).toBe("over"))
  step("the clear should have failed", () => expect(cleared.contents).toBe("failed"))

  let rec until = async reached =>
    if !reached() {
      await Promise.make((resolve, _) => setTimeout(() => resolve(), 0)->ignore)
      await until(reached)
    }
  let closed = ref(false)
  let following: ref<option<TiliaQuery.Channel.follow<entry>>> = ref(None)
  let kept: ref<option<TiliaQuery.scopes>> = ref(None)
  step("a store over this keyspace keeps {string}", async (scope: string) => {
    let (online, _) = Tilia.signal(true)
    let (_, store) = TiliaQuery.make({
      id: (entry: entry) => entry.key,
      matches: (_: string, _) => true,
      store: TiliaQuery.Store.make({
        online,
        find: (_, _) => (),
        upsert: (_, _) => (),
        remove: (_, _) => (),
        persist: kv.contents,
        scopes: {
          scope: query => Some(query),
          follow: (_, ~stamp as _, channel) => {
            channel.finally(() => closed := true)
            following := Some(channel)
          },
        },
      }),
    })
    kept := store._alone(_ => ())->Option.flatMap(({?scopes}) => scopes)
    (kept.contents->Option.getOrThrow).keep(scope)
    await until(() => following.contents !== None)
  })
  step("the follow sends the whole scope with stamp {string}", async (
    stamp: string,
    table: array<array<string>>,
  ) => {
    (following.contents->Option.getOrThrow).whole(toRecords(table), ~stamp)
    let scopes = kept.contents->Option.getOrThrow
    await until(() => closed.contents || scopes.kept->Dict.valuesToArray->Array.includes(TiliaQuery.Local))
  })
  step("the store should keep {string} as {string}", (scope: string, claim: string) =>
    expect((kept.contents->Option.getOrThrow).kept->Dict.get(scope)).toEqual(
      Some(claim === "local" ? TiliaQuery.Local : Partial),
    )
  )

  step("{number} transaction(s) should have written", (count: float) =>
    expect(fake().writes).toBe(count->Float.toInt)
  )

  step("an error should have been reported", () =>
    expect(errors.contents->Array.length > 0).toBe(true)
  )
})
