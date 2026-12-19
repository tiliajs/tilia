open EpureVitest
open MakeWorld

// The browser around the worker: a SharedWorker per version of the app, the
// ports, the lock and the channel between workers. Requests and replies
// arrive on the microtask queue, except while the replies are held: that is
// how a page acts on something the worker has already left behind.

type running = {
  version: string,
  mutable alive: bool,
  mutable connect: TiliaQueryWorker.port => unit,
  mutable tick: unit => unit,
}

type browser = {
  workers: array<running>,
  mutable held: option<array<unit => unit>>,
  mutable owner: option<(running, unit => unit)>,
  mutable starting: option<running>,
}

let soon = f => Promise.resolve()->Promise.thenResolve(f)->ignore

// Scenarios run side by side in one process, so the globals are installed once
// and every call is told apart by the name of its store.
type request = (unit => unit, unit => unit) => unit
let locks: dict<request> = Dict.make()
let install: dict<request> => unit = %raw(`
function install(locks) {
  const listeners = new Set();
  Object.defineProperty(globalThis.navigator, "locks", {
    configurable: true,
    value: {
      request: (name, _options, taken) =>
        new Promise((_, reject) => locks[name](taken, () => reject(new Error("stolen")))),
    },
  });
  globalThis.BroadcastChannel = class {
    constructor(name) { this.name = name; listeners.add(this); }
    postMessage(data) {
      for (const other of listeners) {
        if (other !== this && other.name === this.name) {
          Promise.resolve().then(() => other.onmessage?.({data}));
        }
      }
    }
  };
}`)
install(locks)
let count = ref(0)

let connector: unit => TiliaQueryWorker.port => unit = %raw(`
function connector() {
  const onconnect = globalThis.onconnect;
  return (port) => onconnect({ports: [port]});
}`)

let makePort = (postMessage, ~close=() => ()): TiliaQueryWorker.port => {
  postMessage,
  onmessage: _ => (),
  close,
}

type tab = {
  query: TiliaQuery.t<query, card>,
  store: TiliaQuery.Store.t<card>,
  mutable view: TiliaQuery.loadable<array<card>>,
  mutable painted: array<string>,
  mutable replaced: int,
  mutable errors: array<string>,
  mutable close: unit => unit,
}

let paint = (card: card) => `${card.id} ${card.translation} ${card.seen}`

given1("an {string} training app in a worker", ({step}, status: string) => {
  let (online, setOnline) = Tilia.signal(status === "online")
  let (now, setNow) = Tilia.signal(0.0)
  let network = Network.make()
  let papabase = Papabase.make(network)
  let dexme = Dexme.make()
  let live = Live.make(network)
  let push = Push.make()
  let rules = Rules.make()

  let browser = {workers: [], held: None, owner: None, starting: None}
  count := count.contents + 1
  let name = `cards ${count.contents->Int.toString}`
  locks->Dict.set(`@tilia/query ${name}`, (taken, lost) => {
    let running = browser.starting->Option.getOrThrow
    let before = browser.owner
    browser.owner = Some((running, lost))
    soon(() => {
      switch before {
      | Some(({alive: true}, lost)) => lost()
      | _ => ()
      }
      if running.alive {
        taken()
      }
    })
  })

  let setup = (): TiliaQuery.config<query, card, TiliaQuery.Store.t<card>> => {
    id,
    matches,
    sort: _query => array => array->Array.toSorted(sortBySeen),
    now: () => now.value,
    store: TiliaQuery.Store.custom({
      remote: Push.wrap(
        push,
        Rules.wrap(
          rules,
          network,
          Live.wrap(live, papabase, PapabaseAdaptor.make(papabase, online)),
        ),
      ),
      persist: DexmeKv.make(dexme),
      merge: TiliaQuery.Store.byMember({ignore: ["version"]}),
    }),
  }

  let running = version =>
    switch browser.workers->Array.find(worker => worker.alive && worker.version === version) {
    | Some(worker) => worker
    | None =>
      let worker = {version, alive: true, connect: _ => (), tick: () => ()}
      browser.starting = Some(worker)
      worker.tick = TiliaQueryWorker.serve(setup(), ~name)
      worker.connect = connector()
      browser.workers->Array.push(worker)
      worker
    }

  // How often each tab asked a question, whatever the answer.
  let asked: dict<int> = Dict.make()
  let start = (name, version, ()): TiliaQueryWorker.worker => {
    let worker = running(version)
    let closed = ref(false)
    let outside = ref(None)
    let inside = makePort(data => {
      let deliver = () =>
        if !closed.contents {
          outside.contents->Option.forEach((port: TiliaQueryWorker.port) =>
            port.onmessage({"data": data})
          )
        }
      if worker.alive {
        switch browser.held {
        | Some(held) => held->Array.push(deliver)
        | None => soon(deliver)
        }
      }
    })
    let port = makePort(
      data => {
        if data->String.includes(`"Find"`) {
          asked->Dict.set(name, asked->Dict.get(name)->Option.getOr(0) + 1)
        }
        soon(() =>
          if worker.alive {
            inside.onmessage({"data": data})
          }
        )
      },
      ~close=() => closed := true,
    )
    outside := Some(port)
    worker.connect(inside)
    {port: port}
  }

  let tabs: dict<tab> = Dict.make()
  let tab = name => tabs->Dict.get(name)->Option.getOrThrow(~message=`no tab "${name}"`)
  let settled = () => Promise.make((resolve, _) => setTimeout(() => resolve(), 0)->ignore)

  let openTab = (~deck="spanish", name, version) => {
    let replaced = ref(() => ())
    let failed = ref(_ => ())
    let (query, store) = TiliaQuery.make({
      id,
      matches,
      sort: _query => array => array->Array.toSorted(sortBySeen),
      now: () => now.value,
      store: TiliaQueryWorker.shared(start(name, version, ...), ~replaced=() =>
        replaced.contents()
      ),
      onError: (~query as _, ~message) => failed.contents(message),
    })
    let tab = {
      query,
      store,
      view: TiliaQuery.Loading,
      painted: [],
      replaced: 0,
      errors: [],
      close: () => (),
    }
    replaced := (() => tab.replaced = tab.replaced + 1)
    failed := (message => tab.errors = tab.errors->Array.concat([message]))
    tab.close = Tilia.observe(() => {
      tab.view = query.array({deck, seen: None})
      tab.painted = switch tab.view {
      | TiliaQuery.Loaded({data}) => data->Array.map(paint)
      | _ => []
      }
    })
    tabs->Dict.set(name, tab)
    settled()
  }

  step("a set of language cards on a remote", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )

  step("tab {string} opens the deck", (name: string) => openTab(name, "1"))
  step("tab {string} opens the {string} deck", (name: string, deck: string) =>
    openTab(~deck=deck->String.toLowerCase, name, "1")
  )
  step("tab {string} opens the deck in a new version", (name: string) => openTab(name, "2"))

  let advance = ms => {
    setNow(now.value + ms)
    network.flush()
    settled()
  }
  step("time passes", async () => {
    await advance(1.0)
    await settled()
  })

  // Pages first: a worker must not answer a heartbeat it has not been sent.
  let tick = async () => {
    tabs->Dict.valuesToArray->Array.forEach(tab => tab.query.tick())
    await settled()
    browser.workers->Array.forEach(worker =>
      if worker.alive {
        worker.tick()
      }
    )
    await settled()
  }
  step("{number} seconds pass", async (seconds: float) => {
    await advance(seconds * 1000.0)
    await tick()
  })
  // Minutes, with the heartbeats that fall in them.
  step("{number} minutes pass", async (minutes: float) => {
    for _ in 1 to Float.toInt(minutes * 4.0) {
      await advance(15_000.0)
      await tick()
    }
  })

  step("I go {string}", async (status: string) => {
    setOnline(status === "online")
    await settled()
  })

  step("the replies of the worker are held", () => browser.held = Some([]))
  step("the next reply arrives", async () => {
    let held = browser.held->Option.getOrThrow
    let deliver = held->Array.shift->Option.getOrThrow(~message="no reply is held")
    deliver()
    await settled()
  })
  step("the replies arrive", async () => {
    let held = browser.held->Option.getOrThrow
    browser.held = None
    held->Array.forEach(deliver => deliver())
    await settled()
  })

  step("the browser stops the worker", () =>
    browser.workers->Array.forEach(worker => worker.alive = false)
  )
  step("{number} worker(s) should have started", (count: float) =>
    expect(browser.workers->Array.length).toBe(Float.toInt(count))
  )

  step("tab {string} disappears", (name: string) => {
    (tab(name)).close()
    tabs->Dict.delete(name)
  })

  // A frozen page keeps its state and hears nothing, and no timer of it runs.
  let frozen: dict<tab> = Dict.make()
  step("tab {string} freezes", (name: string) => {
    frozen->Dict.set(name, tab(name))
    tabs->Dict.delete(name)
  })
  step("tab {string} wakes up", (name: string) =>
    tabs->Dict.set(name, frozen->Dict.get(name)->Option.getOrThrow)
  )

  let row = (name, id) =>
    switch (tab(name)).view {
    | TiliaQuery.Loaded({data}) =>
      data->Array.find(card => card.id === id)->Option.getOrThrow(~message=`no card "${id}"`)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }

  step("tab {string} sets seen of {string} to {string}", async (name: string, id: string, seen: string) => {
    (tab(name)).store.upsert({...row(name, id), seen})
    await settled()
  })
  step("tab {string} sets translation of {string} to {string}", async (
    name: string,
    id: string,
    translation: string,
  ) => {
    (tab(name)).store.upsert({...row(name, id), translation})
    await settled()
  })
  step("tab {string} edits seen of {string} in place to {string}", async (
    name: string,
    id: string,
    seen: string,
  ) => {
    let card = row(name, id)
    card.seen = seen
    (tab(name)).store.upsert(card)
    await settled()
  })
  step("tab {string} removes {string}", async (name: string, id: string) => {
    (tab(name)).store.remove(id)
    await settled()
  })
  step("tab {string} receives", async (name: string, table: array<array<string>>) => {
    (tab(name)).store.receive.changed(toRecords(table))
    await settled()
  })

  step("tab {string} should show {string}", (name: string, card: string) =>
    expect((tab(name)).painted).toContain(card)
  )
  step("tab {string} should not show {string}", (name: string, id: string) =>
    expect((tab(name)).painted->Array.some(card => card->String.startsWith(id))).toBe(false)
  )
  step("tab {string} should claim {string}", (name: string, claim: string) =>
    switch (tab(name)).view {
    | TiliaQuery.Loaded({claim: actual}) => expect((actual :> string)).toBe(claim)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }
  )
  step("tab {string} should have asked {number} time(s)", (name: string, count: float) =>
    expect(asked->Dict.get(name)).toEqual(Some(Float.toInt(count)))
  )
  step("the remote is failing with {string}", (message: string) =>
    papabase._failing(Some(message))
  )
  step("tab {string} should have been told {string}", (name: string, message: string) =>
    expect((tab(name)).errors).toContain(message)
  )
  step("tab {string} writes", async (name: string, table: array<array<string>>) => {
    toRecords(table)->Array.forEach(card => (tab(name)).store.upsert(card))
    await settled()
  })
  step("tab {string} should be offline with no data", (name: string) =>
    expect((tab(name)).view).toMatchObject(TiliaQuery.NoData({reason: TiliaQuery.Offline}))
  )
  step("tab {string} should have {number} pending", (name: string, count: float) =>
    expect((tab(name)).store.status.pending).toBe(Float.toInt(count))
  )
  step("tab {string} should have {number} rejected", (name: string, count: float) =>
    expect((tab(name)).store.status.rejected->Array.length).toBe(Float.toInt(count))
  )
  step("tab {string} should have been replaced {number} time(s)", (name: string, count: float) =>
    expect((tab(name)).replaced).toBe(Float.toInt(count))
  )

  let first = name => (tab(name)).store.status.rejected->Array.get(0)->Option.getOrThrow
  step("tab {string} should have the rejection {string}", (name: string, tag: string) =>
    expect(first(name)).toMatchObject({"rejection": tag})
  )
  step("tab {string} discards the rejection", async (name: string) => {
    (tab(name)).store.discard(first(name))
    await settled()
  })
  step("tab {string} retries the rejection", async (name: string) => {
    (tab(name)).store.retry(first(name))
    await settled()
  })
  // A dialog holds the record it shows while the list is sent again.
  let kept = ref(None)
  step("tab {string} keeps the rejection", (name: string) => kept := Some(first(name)))
  step("the kept rejection should be the one in tab {string}", (name: string) =>
    expect(kept.contents === Some(first(name))).toBe(true)
  )

  step("the remote rejects {string} with {string}", (id: string, message: string) =>
    rules.rejects->Dict.set(id, (message, TiliaQuery.Refused))
  )
  step("the remote stops rejecting {string}", (id: string) => rules.rejects->Dict.delete(id))
  step("the remote supports live queries", () => live.enabled = true)
  step("the remote fetch should have run {number} time(s)", (count: float) =>
    expect(live.fetches).toBe(Float.toInt(count))
  )
  step("the source teardown should have run {number} time(s)", (count: float) =>
    expect(live.cleanups).toBe(Float.toInt(count))
  )
  step("the remote push should have been attempted {number} time(s)", (count: float) =>
    expect(push.attempts).toBe(Float.toInt(count))
  )
  step("the remote should have {string}", (card: string) =>
    expect(papabase._select(_ => true)->Array.map(paint)).toContain(card)
  )
  step("the remote should not have {string}", (id: string) =>
    expect(papabase._select(card => card.id === id)->Array.length).toBe(0)
  )
})
