open EpureVitest
open MakeWorld

// Step definitions for Scope.feature: one store that is alone with its storage,
// as the store of the worker is, and a person who opens several lists at once.

type view = {
  mutable answer: TiliaQuery.loadable<array<card>>,
  mutable painted: array<string>,
  close: unit => unit,
}

type app = {
  query: TiliaQuery.t<query, card>,
  store: TiliaQuery.Store.t<card>,
  scopes: TiliaQuery.scopes,
  kill: unit => unit,
}

type entry = {stamp?: string}
@scope("JSON") @val external parseEntry: string => entry = "parse"
type record = {ids: array<string>}
@scope("JSON") @val external parseRecord: string => record = "parse"

let paint = (card: card) => `${card.id} ${card.translation} ${card.seen}`
let everything = "all cards"

given1("an {string} training app that can keep decks", ({step}, status: string) => {
  let (online, setOnline) = Tilia.signal(status === "online")
  let (now, setNow) = Tilia.signal(0.0)
  let network = Network.make()
  let papabase = Papabase.make(network)
  let decks = Decks.make(papabase)
  let dexme = Dexme.make()
  let disk = Disk.make()
  let live = Live.make(network)
  let push = Push.make()
  let rules = Rules.make()
  let asks: array<string> = []
  let errors: array<string> = []
  let eras: array<string> = []
  // The deck that the app names by mistake for a query of all cards.
  let mistake = ref(None)

  let settled = () => Promise.make((resolve, _) => setTimeout(() => resolve(), 0)->ignore)

  let start = () => {
    // A store that the browser stopped does nothing more.
    let alive = ref(true)
    let kv = DexmeKv.make(dexme)
    let persist = Disk.wrap(
      disk,
      {
        get: (~tag, ~keys=?, ~set) =>
          kv.get(~tag, ~keys?, ~set=values =>
            if alive.contents {
              set(values)
            }
          ),
        keys: kv.keys,
        set: (~tag, ~key, value) =>
          if alive.contents {
            kv.set(~tag, ~key, value)
          },
      },
    )
    let remote = Push.wrap(
      push,
      Rules.wrap(rules, network, Live.wrap(live, papabase, PapabaseAdaptor.make(papabase, online))),
    )
    let (query, store) = TiliaQuery.make({
      id,
      matches,
      sort: _query => array => array->Array.toSorted(sortBySeen),
      now: () => now.value,
      onError: (~query as _, ~message) => errors->Array.push(message),
      store: TiliaQuery.Store.custom({
        remote: {
          ...remote,
          fetch: (query, channel) => {
            asks->Array.push(query.deck === "" ? everything : query.deck)
            remote.fetch(query, channel)
          },
        },
        persist,
        merge: TiliaQuery.Store.byMember({ignore: ["version"]}),
        scopes: {
          scope: ({deck}) => deck === "" ? mistake.contents : Some(deck),
          follow: Decks.follow(decks),
        },
      }),
    })
    let {?scopes} = store._alone(era => eras->Array.push(era))->Option.getOrThrow
    let scopes = scopes->Option.getOrThrow
    {query, store, scopes, kill: () => alive := false}
  }

  let running = ref(start())
  let app = () => running.contents
  let views: dict<view> = Dict.make()
  let view = name =>
    views->Dict.get(name->String.toLowerCase)->Option.getOrThrow(~message=`"${name}" is not open`)

  step("a set of language cards on a remote", async (table: array<array<string>>) => {
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
    await settled()
  })

  // ================ The app

  let open_ = (name, query) => {
    let answer = ref(TiliaQuery.Loading)
    let painted = ref([])
    let view = ref(None)
    let close = Tilia.observe(() => {
      answer := app().query.array(query)
      painted :=
        switch answer.contents {
        | TiliaQuery.Loaded({data}) => data->Array.map(paint)
        | _ => []
        }
      view.contents->Option.forEach(
        view => {
          view.answer = answer.contents
          view.painted = painted.contents
        },
      )
    })
    let opened = {answer: answer.contents, painted: painted.contents, close}
    view := Some(opened)
    views->Dict.set(name->String.toLowerCase, opened)
    settled()
  }
  step("I open the {string} deck", (deck: string) =>
    open_(deck, {deck: deck->String.toLowerCase, seen: None})
  )
  step("I open the {string} deck filtered by seen {string}", (deck: string, seen: string) =>
    open_(deck, {deck: deck->String.toLowerCase, seen: Some(seen)})
  )
  step("I open all cards seen {string}", (seen: string) =>
    open_(everything, {deck: "", seen: Some(seen)})
  )
  let close = name => {
    view(name).close()
    views->Dict.delete(name->String.toLowerCase)
  }
  step("I close the {string} deck", close)
  step("I close all cards", () => close(everything))

  let stop = () => {
    views->Dict.keysToArray->Array.forEach(close)
    app().kill()
  }
  step("the browser stops the app", stop)
  step("I restart the app", () => {
    stop()
    running := start()
    settled()
  })
  step("I dispose the app", () => app().query.dispose())
  step("I go {string}", async (status: string) => {
    setOnline(status === "online")
    await settled()
  })

  let advance = ms => {
    setNow(now.value + ms)
    network.flush()
    settled()
  }
  let tick = () => {
    app().query.tick()
    settled()
  }
  step("time passes", async () => {
    await advance(1.0)
    await settled()
  })
  step("{number} seconds pass", async (seconds: float) => {
    await advance(seconds * 1000.0)
    await tick()
  })
  // Minutes, with the heartbeats that fall in them.
  step("{number} minutes pass", async (minutes: float) =>
    for _ in 1 to Float.toInt(minutes * 4.0) {
      await advance(15_000.0)
      await tick()
    }
  )
  step("{number} days pass", async (days: float) => {
    await advance(days * 86_400_000.0)
    await tick()
  })

  let shows = (name, card) => expect(view(name).painted).toContain(card)
  let hides = (name, id) =>
    expect(view(name).painted->Array.some(card => card->String.startsWith(id))).toBe(false)
  let claims = (name, claim) =>
    switch view(name).answer {
    | TiliaQuery.Loaded({claim: actual}) => expect((actual :> string)).toBe(claim)
    | _ => throw(Invalid_argument(`"${name}" is not loaded`))
    }
  step("the {string} deck should show {string}", shows)
  step("the {string} deck should not show {string}", hides)
  step("the {string} deck should claim {string}", claims)
  step("all cards should show {string}", (card: string) => shows(everything, card))
  step("all cards should not show {string}", (id: string) => hides(everything, id))
  step("all cards should claim {string}", (claim: string) => claims(everything, claim))
  step("the {string} deck should show no card", (name: string) =>
    expect(view(name).painted).toEqual([])
  )
  step("the {string} deck should be offline with no data", (name: string) =>
    expect(view(name).answer).toMatchObject(TiliaQuery.NoData({reason: TiliaQuery.Offline}))
  )

  step("I should have been told {string}", (message: string) => expect(errors).toContain(message))
  step("I should have been told that {string} must be sent whole first", (deck: string) =>
    expect(errors).toEqual([
      `the first answer of the follow of "${deck->String.toLowerCase}" must be the whole scope`,
    ])
  )
  step("I should have been told that {string} is not in {string}", (id: string, deck: string) =>
    expect(errors).toEqual([
      `row "${id}" answers this query and is not in scope "${deck->String.toLowerCase}"`,
    ])
  )
  step("I should have been told nothing", () => expect(errors).toEqual([]))

  // ================ Kept decks

  step("I keep the {string} deck", async (deck: string) => {
    app().scopes.keep(deck->String.toLowerCase)
    await settled()
  })
  step("I keep the {string} and {string} decks together", async (first: string, second: string) => {
    app().scopes.keep(first->String.toLowerCase)
    app().scopes.keep(second->String.toLowerCase)
    await settled()
  })
  step("I release the {string} deck", async (deck: string) => {
    app().scopes.release(deck->String.toLowerCase)
    await settled()
  })
  step("I drop the {string} deck", async (deck: string) => {
    app().scopes.drop(deck->String.toLowerCase)
    await settled()
  })
  let claim = deck => app().scopes.kept->Dict.get(deck->String.toLowerCase)
  step("I should keep {string} as {string}", (deck: string, expected: string) =>
    expect(claim(deck)->Option.map(claim => (claim :> string))).toEqual(Some(expected))
  )
  step("I should not keep {string}", (deck: string) => expect(claim(deck)).toEqual(None))

  let lists: array<string> = []
  step("I watch the list of kept decks", () => {
    let {scopes} = app()
    Tilia.observe(() => lists->Array.push(scopes.kept->Dict.keysToArray->Array.join(" ")))->ignore
  })
  step("the lists I saw should be", (table: array<array<string>>) =>
    expect(lists).toEqual(
      table
      ->Array.slice(~start=1, ~end=table->Array.length)
      ->Array.map(row => row->Array.getUnsafe(0)),
    )
  )

  let stamp = deck =>
    (
      dexme.entries._select(entry =>
        entry.key === DexmeKv.kvKey(~tag="keep", ~key=deck->String.toLowerCase)
      )
      ->Array.get(0)
      ->Option.getOrThrow(~message=`"${deck}" is not stored as kept`)
    ).value->parseEntry
  step("the stored stamp of {string} should not cover {string}", (deck: string, id: string) => {
    let stamp = stamp(deck).stamp->Option.flatMap(stamp => Int.fromString(stamp))->Option.getOrThrow
    expect(papabase._log->Array.findIndex(((logged, _)) => logged === id) >= stamp).toBe(true)
  })

  // ================ The follow of a deck

  let feed = deck =>
    decks.feeds
    ->Array.findLast(feed => feed.deck === deck->String.toLowerCase)
    ->Option.getOrThrow(~message=`no follow of "${deck}"`)
  let say = async (deck, f) => {
    f(feed(deck))
    await settled()
  }

  step("the follow of {string} stops", (deck: string) => say(deck, ({channel}) => channel.end()))
  step("the follow of {string} fails with {string}", (deck: string, message: string) =>
    say(deck, ({channel}) => channel.fail(message))
  )
  step("the follow of {string} does not say that it is live", (deck: string) =>
    decks.quiet->Set.add(deck->String.toLowerCase)
  )
  step("the follow of {string} says that it is live", (deck: string) =>
    say(deck, ({channel}) => channel.live())
  )
  step("the follow of {string} says that the deck is lost", (deck: string) =>
    say(deck, ({channel}) => channel.lost())
  )
  step("the closed follow of {string} says that the deck is lost", async (deck: string) => {
    let closed =
      decks.feeds
      ->Array.find(feed => feed.deck === deck->String.toLowerCase)
      ->Option.getOrThrow
    expect(closed.running).toBe(false)
    closed.channel.lost()
    await settled()
  })
  step("the follow of {string} is held", (deck: string) =>
    decks.held->Set.add(deck->String.toLowerCase)
  )
  step("the follow of {string} sends only changes", (deck: string) =>
    say(deck, ({channel}) => channel.changes([], ~removed=[], ~stamp="1"))
  )
  step("the follow of {string} sends the whole deck", (deck: string) =>
    say(
      deck,
      feed => {
        feed.sent = None
        Decks.send(decks, feed)
      },
    )
  )
  step("the follow of {string} is no longer held", (deck: string) =>
    say(
      deck,
      feed => {
        decks.held->Set.delete(feed.deck)->ignore
        Decks.send(decks, feed)
      },
    )
  )
  // The remote wrote it before a word of another source that arrived first.
  step("an older change of the follow of {string} arrives", (
    deck: string,
    table: array<array<string>>,
  ) =>
    say(deck, ({channel, sent}) =>
      channel.changes(
        toRecords(table),
        ~removed=[],
        ~stamp=sent->Option.getOr(0)->Int.toString,
      )
    )
  )
  // At once, before anything that is on its way.
  let deliver = (deck, table) =>
    say(deck, feed => {
      toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
      Decks.send(decks, feed)
    })
  step("the follow of {string} delivers", deliver)
  step("the follow of {string} delivers at once {string} and {string}", async (
    deck: string,
    first: string,
    second: string,
  ) => {
    let feed = feed(deck)
    [first, second]->Array.forEach(
      id => {
        papabase.upsert({
          id,
          deck: deck->String.toLowerCase,
          english: "new",
          translation: "nuevo",
          seen: "0",
        })->ignore
        Decks.send(decks, feed)
      },
    )
    await settled()
  })
  let leaves = (deck, id) => {
    let deck = deck->String.toLowerCase
    decks.gone->Set.add(`${deck}/${id}`)
    papabase._log->Array.push((id, deck))
  }
  step("the follow of {string} removes {string}", (deck: string, id: string) =>
    say(
      deck,
      feed => {
        leaves(deck, id)
        Decks.send(decks, feed)
      },
    )
  )
  step("the card {string} is also in the {string} deck", (id: string, deck: string) => {
    let deck = deck->String.toLowerCase
    decks.guests->Set.add(`${deck}/${id}`)
    papabase._log->Array.push((id, deck))
  })
  step("the card {string} leaves the {string} deck", (id: string, deck: string) => {
    leaves(deck, id)
    papabase._wrote.contents()
  })
  step("the remote no longer shows the {string} deck", (deck: string) =>
    decks.lost->Set.add(deck->String.toLowerCase)
  )
  step("the app says that all cards are in the {string} deck", (deck: string) =>
    mistake := Some(deck->String.toLowerCase)
  )

  let opened = deck => decks.opened->Array.filter(((at, _)) => at === deck->String.toLowerCase)
  step("the follow of {string} should have opened {number} time(s)", (deck: string, count: float) =>
    expect(opened(deck)->Array.length).toBe(Float.toInt(count))
  )
  let lastStamp = deck => opened(deck)->Array.at(-1)->Option.flatMap(((_, stamp)) => stamp)
  step("the follow of {string} should have opened with no stamp", (deck: string) =>
    expect(lastStamp(deck)).toEqual(None)
  )
  step("the follow of {string} should have opened with the stored stamp", (deck: string) => {
    expect(lastStamp(deck) !== None).toBe(true)
    expect(lastStamp(deck)).toEqual(stamp(deck).stamp)
  })
  step("the follow teardown of {string} should have run {number} time(s)", (
    deck: string,
    count: float,
  ) =>
    expect(
      decks.closed->Array.filter(closed => closed === deck->String.toLowerCase)->Array.length,
    ).toBe(Float.toInt(count))
  )

  // ================ The remote

  step("the remote is updated with", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )
  step("the remote removes {string}", (id: string) => papabase.remove(id)->ignore)
  step("the remote supports live queries", () => live.enabled = true)
  // The whole answer is the cards of the list, with these ones replaced.
  step("the live source delivers", async (table: array<array<string>>) => {
    let delivered: array<card> = toRecords(table)
    let replaced = card => delivered->Array.find(row => row.id === card.id)->Option.getOr(card)
    let {live}: TiliaQuery.Channel.read<card> = live.channel->Option.getOrThrow
    live(papabase._select(card => card.seen === "0")->Array.map(replaced))
    await settled()
  })
  step("the remote push is unavailable", () => push.unavailable = true)
  step("the remote push recovers", () => push.unavailable = false)
  step("the remote rejects {string} with {string}", (id: string, message: string) =>
    rules.rejects->Dict.set(id, (message, TiliaQuery.Refused))
  )
  step("the remote stops rejecting {string}", (id: string) => rules.rejects->Dict.delete(id))
  step("the remote conflicts {string} with", (id: string, table: array<array<string>>) =>
    rules.conflicts->Dict.set(id, toRecords(table)->Array.getUnsafe(0))
  )
  step("the remote should have been asked for {string} {number} time(s)", (
    deck: string,
    count: float,
  ) =>
    expect(asks->Array.filter(ask => ask === deck->String.toLowerCase)->Array.length).toBe(
      Float.toInt(count),
    )
  )
  step("the remote push should have been attempted {number} time(s)", (count: float) =>
    expect(push.attempts).toBe(Float.toInt(count))
  )
  step("the remote should have {string}", (card: string) =>
    expect(papabase._select(_ => true)->Array.map(paint)).toContain(card)
  )

  // ================ Writes

  let row = id =>
    views
    ->Dict.valuesToArray
    ->Array.findMap(({answer}) =>
      switch answer {
      | TiliaQuery.Loaded({data}) => data->Array.find(card => card.id === id)
      | _ => None
      }
    )
    ->Option.getOrThrow(~message=`no card "${id}" on the screen`)
  step("I upsert", async (table: array<array<string>>) => {
    toRecords(table)->Array.forEach(card => app().store.upsert(card))
    await settled()
  })
  step("I set seen of {string} to {string}", async (id: string, seen: string) => {
    app().store.upsert({...row(id), seen})
    await settled()
  })
  step("I move {string} to the {string} deck", async (id: string, deck: string) => {
    app().store.upsert({...row(id), deck: deck->String.toLowerCase})
    await settled()
  })
  step("I remove {string}", async (id: string) => {
    app().store.remove(id)
    await settled()
  })
  step("I retry the rejection", async () => {
    app().store.retry(app().store.status.rejected->Array.getUnsafe(0))
    await settled()
  })
  step("the subscription changes", async (table: array<array<string>>) => {
    app().store.receive.changed(toRecords(table))
    await settled()
  })
  step("the subscription removes {string}", async (id: string) => {
    app().store.receive.removed([id])
    await settled()
  })
  step("status should have {number} pending", (count: float) =>
    expect(app().store.status.pending).toBe(Float.toInt(count))
  )
  step("status should have {number} rejected", (count: float) =>
    expect(app().store.status.rejected->Array.length).toBe(Float.toInt(count))
  )
  step("status should have the rejection {string}", (tag: string) =>
    expect(app().store.status.rejected->Array.get(0)->Option.getOrThrow).toMatchObject({
      "rejection": tag,
    })
  )

  // ================ Local storage

  let entries = tag =>
    dexme.entries._select(entry => entry.key->String.startsWith(DexmeKv.prefix(tag)))
  let stored = () =>
    entries(TiliaQuery.Store.rowTag)->Array.map(entry => DexmeIndex.parseCard(entry.value))
  step("local should have {string}", (card: string) =>
    expect(stored()->Array.map(paint)).toContain(card)
  )
  step("local should not have {string}", (id: string) =>
    expect(stored()->Array.some(card => card.id === id)).toBe(false)
  )
  step("local storage loses the card {string}", (id: string) =>
    dexme.entries.delete(DexmeKv.kvKey(~tag=TiliaQuery.Store.rowTag, ~key=id))->ignore
  )
  step("no query record should root {string}", (id: string) =>
    expect(entries("query")->Array.some(entry => entry.key === `query/__id:${id}`)).toBe(false)
  )
  step("no query record should list {string}", (id: string) =>
    expect(
      entries("query")->Array.some(entry => parseRecord(entry.value).ids->Array.includes(id)),
    ).toBe(false)
  )
  step("local storage should be empty", () =>
    expect(
      dexme.entries._select(
        entry => !(entry.key->String.startsWith(DexmeKv.prefix("era"))),
      )->Array.map(entry => entry.key),
    ).toEqual([])
  )

  step("the browser closes the database", () => disk.closed = true)
  step("every transaction aborts", () => disk.aborted = true)
  step("the next transaction aborts", () => {
    disk.aborted = true
    disk.once = true
  })
  step("transactions succeed again", () => disk.aborted = false)
  step("the reads of local storage are held", () => disk.held = Some([]))
  let answer = async () => {
    let held = disk.held->Option.getOrThrow(~message="no read is held")
    (held->Array.shift->Option.getOrThrow(~message="no read is held"))()
    await settled()
  }
  step("the next {number} reads of local storage answer", async (count: float) =>
    for _ in 1 to Float.toInt(count) {
      await answer()
    }
  )
  step("the reads of local storage answer", async () => {
    while disk.held->Option.mapOr(0, Array.length) > 0 {
      await answer()
    }
    disk.held = None
  })

  step("I clear the store", async () => {
    app().store.clear()->Promise.catch(async _ => ())->ignore
    await settled()
  })
  // The worker tells its pages: the era that a page knows says which clear it
  // has heard of.
  step("the app should know {number} era(s)", (count: float) =>
    expect(Set.fromArray(eras)->Set.size).toBe(Float.toInt(count))
  )
})
