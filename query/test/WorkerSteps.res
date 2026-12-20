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
  /** Closes its channel to the other workers. */
  mutable mute: unit => unit,
}

type browser = {
  workers: array<running>,
  mutable held: option<array<unit => unit>>,
  mutable wire: option<string>,
  mutable starting: option<running>,
}

let soon = f => Promise.resolve()->Promise.thenResolve(f)->ignore

// Scenarios run side by side in one process, so the globals are installed once
// and every call is told apart by the name of its store.
type options
type hold = unit => promise<unit>
type request = (options, hold) => promise<unit>
let locks: dict<request> = Dict.make()
let errors: array<string> = []
/** The lock of one store. `request` asks as the worker that starts, and `release`
 gives back what a worker that stopped had. `expire` ends the time of those that wait. */
type lock = {
  request: request,
  release: running => unit,
  expire: unit => unit,
  /** The worker that loses its lock does not hear so. */
  mutable quiet: bool,
}
let lock: (unit => running) => lock = %raw(`
function lock(starting) {
  const owners = new Map(), queue = [];
  let holder;
  const grant = () => {
    if (holder || !queue.length) return;
    const mine = (holder = queue.shift());
    const done = (settle) => (value) => {
      settle(value);
      if (holder === mine) {
        holder = undefined;
        grant();
      }
    };
    Promise.resolve()
      .then(() => owners.get(mine.hold).alive && mine.hold())
      .then(done(mine.resolve), done(mine.reject));
  };
  const lock = {
    quiet: false,
    request: (options, hold) =>
      new Promise((resolve, reject) => {
        if (!owners.has(hold)) owners.set(hold, starting());
        const mine = {hold, resolve, reject};
        if (options.steal) {
          const before = holder;
          holder = undefined;
          queue.unshift(mine);
          grant();
          // It hears so in its own time.
          setTimeout(() => lock.quiet || before?.reject(new Error("stolen")), 0);
        } else {
          queue.push(mine);
          options.signal.addEventListener("abort", () => {
            const i = queue.indexOf(mine);
            if (i >= 0) {
              queue.splice(i, 1);
              reject(options.signal.reason);
            }
          });
          grant();
        }
      }),
    expire: () => queue.splice(0).forEach(({reject}) => reject(new Error("limit"))),
    release: (worker) => {
      if (holder && owners.get(holder.hold) === worker) {
        holder = undefined;
        grant();
      }
    },
  };
  return lock;
}`)
let install: (dict<request>, array<string>) => unit => unit => unit = %raw(`
function install(locks, errors) {
  const listeners = new Set();
  Object.defineProperty(globalThis.navigator, "locks", {
    configurable: true,
    value: {request: (name, options, hold) => locks[name](options, hold)},
  });
  globalThis.BroadcastChannel = class {
    constructor(name) { this.name = name; listeners.add(this); }
    postMessage(data) {
      for (const other of listeners) {
        if (other !== this && other.name === this.name) {
          Promise.resolve().then(() => listeners.has(other) && other.onmessage?.({data}));
        }
      }
    }
  };
  const error = console.error;
  console.error = (...said) =>
    String(said[0]).startsWith("\`keep\`") ? errors.push(said[0]) : error(...said);
  // What closes the channels of the worker that was made last.
  return () => {
    const last = [...listeners].slice(-2);
    return () => last.forEach((channel) => listeners.delete(channel));
  };
}`)
let lastChannels = install(locks, errors)
// An error of the app reaches the console of the worker. Here it would end the run.
let allow: unit => unit = %raw(`
function allow() {
  const all = process.listeners("unhandledRejection");
  process.removeAllListeners("unhandledRejection");
  process.once("unhandledRejection", () =>
    all.forEach((listener) => process.on("unhandledRejection", listener))
  );
}`)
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

// A port keeps its messages until someone listens.
let patient: TiliaQueryWorker.port => TiliaQueryWorker.port = %raw(`
function patient(port) {
  let listener;
  const early = [];
  Object.defineProperty(port, "onmessage", {
    get: () => listener ?? ((message) => early.push(message)),
    set: (to) => {
      listener = to;
      early.splice(0).forEach((message) => to(message));
    },
  });
  return port;
}`)

type tab = {
  query: TiliaQuery.t<query, card>,
  store: TiliaQuery.Store.t<card>,
  mutable view: TiliaQuery.loadable<array<card>>,
  mutable painted: array<string>,
  mutable replaced: int,
  mutable errors: array<string>,
  mutable close: unit => unit,
  mutable cleared: string,
}

let paint = (card: card) => `${card.id} ${card.translation} ${card.seen}`

let world = ({step}, ~scoped, status: string) => {
  let (online, setOnline) = Tilia.signal(status === "online")
  let (now, setNow) = Tilia.signal(0.0)
  let network = Network.make()
  let papabase = Papabase.make(network)
  let dexme = Dexme.make()
  let live = Live.make(network)
  let push = Push.make()
  let rules = Rules.make()
  let decks = Decks.make(papabase)
  let disk = Disk.make()

  // What the reads of each version wait for, when its worker is slow.
  let slow: dict<array<unit => unit>> = Dict.make()
  let broken = ref(false)
  let inner: ref<option<TiliaQuery.Store.t<card>>> = ref(None)
  let browser = {workers: [], held: None, wire: None, starting: None}
  count := count.contents + 1
  let name = `cards ${count.contents->Int.toString}`
  let lock = lock(() => browser.starting->Option.getOrThrow)
  locks->Dict.set(`@tilia/query ${name}`, lock.request)

  // The worker that has the storage.
  let owner: ref<option<running>> = ref(None)

  // A worker that the browser stopped does nothing more.
  let setup = (worker): TiliaQuery.config<query, card, TiliaQuery.Store.t<card>> => {
    let remote = Push.wrap(
      push,
      Rules.wrap(rules, network, Live.wrap(live, papabase, PapabaseAdaptor.make(papabase, online))),
    )
    let kv = DexmeKv.make(dexme)
    let robbed = ref(() => ())
    {
      id,
      matches,
      sort: _query => array => array->Array.toSorted(sortBySeen),
      now: () => now.value,
      store: TiliaQuery.Store.custom({
        remote: {
          ...remote,
          push: (ops, channel) =>
            if worker.alive {
              if broken.contents {
                broken := false
                throw(Invalid_argument("the push of the app is broken"))
              }
              remote.push(ops, channel)
            },
        },
        persist: Disk.wrap(
          disk,
          {
            get: (~tag, ~keys=?, ~set) =>
              kv.get(~tag, ~keys?, ~set=values =>
                if worker.alive {
                  set(values)
                }
              ),
            keys: (~tag, ~set) =>
              kv.keys(~tag, ~set=keys =>
                switch slow->Dict.get(worker.version) {
                | Some(waiting) => waiting->Array.push(() => set(keys))
                | None => set(keys)
                }
              ),
            set: (~tag, ~key, value) =>
              if worker.alive {
                switch owner.contents {
                | Some(owner) if owner !== worker => soon(() => robbed.contents())
                | _ => kv.set(~tag, ~key, value)
                }
              },
            own: lost => {
              owner := Some(worker)
              robbed := lost
            },
          },
        ),
        merge: TiliaQuery.Store.byMember({ignore: ["version"]}),
        scopes: ?(
          scoped
            ? Some({
                TiliaQuery.Store.scope: ({deck}) => deck === "" ? None : Some(deck),
                follow: Decks.follow(decks),
              })
            : None
        ),
      }),
    }
  }

  let running = version =>
    switch browser.workers->Array.find(worker => worker.alive && worker.version === version) {
    | Some(worker) => worker
    | None =>
      let worker = {version, alive: true, connect: _ => (), tick: () => (), mute: () => ()}
      browser.starting = Some(worker)
      let config = setup(worker)
      let store = (schema, binding) => {
        let (source, store) = config.store(schema, binding)
        inner := Some(store)
        (source, store)
      }
      worker.tick = TiliaQueryWorker.serve({...config, store}, ~name)
      worker.mute = lastChannels()
      worker.connect = connector()
      browser.workers->Array.push(worker)
      worker
    }

  // How often each tab asked a question, whatever the answer.
  let asked: dict<int> = Dict.make()
  // The replies that a tab has not heard yet, for a tab that the browser froze.
  let unheard: dict<array<unit => unit>> = Dict.make()
  // How many lists of the kept decks a tab got.
  let lists: dict<int> = Dict.make()
  let start = (name, version, ()): TiliaQueryWorker.worker => {
    let worker = running(version)
    let closed = ref(false)
    let outside = ref(None)
    let inside = patient(
      makePort(data => {
        let hear = () =>
          if !closed.contents {
            if data->String.includes(`"Scopes"`) {
              lists->Dict.set(name, lists->Dict.get(name)->Option.getOr(0) + 1)
            }
            let data = switch browser.wire {
            | Some(wire) => data->String.replace(`"wire":1`, `"wire":${wire}`)
            | None => data
            }
            outside.contents->Option.forEach((port: TiliaQueryWorker.port) =>
              port.onmessage({"data": data})
            )
          }
        let deliver = () =>
          switch unheard->Dict.get(name) {
          | Some(waiting) => waiting->Array.push(hear)
          | None => hear()
          }
        if worker.alive {
          switch browser.held {
          | Some(held) => held->Array.push(deliver)
          | None => soon(deliver)
          }
        }
      }),
    )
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

  let openTab = (~deck="spanish", ~alone=false, name, version) => {
    let replaced = ref(() => ())
    let failed = ref(_ => ())
    let (query, store) = TiliaQuery.make({
      id,
      matches,
      sort: _query => array => array->Array.toSorted(sortBySeen),
      now: () => now.value,
      store: alone
        ? setup({version, alive: true, connect: _ => (), tick: () => (), mute: () => ()}).store
        : TiliaQueryWorker.shared(start(name, version, ...), ~replaced=() => replaced.contents()),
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
      cleared: "not asked",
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

  let row = (name, id) =>
    switch tab(name).view {
    | TiliaQuery.Loaded({data}) =>
      data->Array.find(card => card.id === id)->Option.getOrThrow(~message=`no card "${id}"`)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }

  step("a set of language cards on a remote", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )

  step("tab {string} opens the deck", (name: string) => openTab(name, "1"))
  step("tab {string} opens the {string} deck", (name: string, deck: string) =>
    openTab(~deck=deck->String.toLowerCase, name, "1")
  )
  step("tab {string} opens the deck in a new version", (name: string) => openTab(name, "2"))
  step("tab {string} sets seen of {string} to {string} while tab {string} opens a new version", (
    name: string,
    id: string,
    seen: string,
    other: string,
  ) => {
    let opened = openTab(other, "2")
    tab(name).store.upsert({...row(name, id), seen})
    opened
  })
  step("tab {string} opens the deck in a newer version", (name: string) => openTab(name, "3"))
  step("tab {string} opens the {string} deck in a new version", (name: string, deck: string) =>
    openTab(~deck=deck->String.toLowerCase, name, "2")
  )
  step("tab {string} opens the deck with its store in the page", (name: string) =>
    openTab(~alone=true, name, "1")
  )
  // Before the worker said a word to it.
  step("tab {string} opens the deck and receives", (name: string, table: array<array<string>>) => {
    let opened = openTab(name, "1")
    tab(name).store.receive.changed(toRecords(table))
    opened
  })
  step("tab {string} opens the deck and writes", (name: string, table: array<array<string>>) => {
    let opened = openTab(name, "1")
    toRecords(table)->Array.forEach(card => tab(name).store.upsert(card))
    opened
  })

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

  let stop = worker => {
    worker.alive = false
    worker.mute()
    lock.release(worker)
  }
  step("the browser stops the worker", () => browser.workers->Array.forEach(stop))
  step("the browser stops the new worker", () =>
    browser.workers->Array.filter(worker => worker.version === "2")->Array.forEach(stop)
  )
  step("the worker of version {string} hears no other worker", (version: string) =>
    browser.workers->Array.forEach(worker =>
      if worker.version === version {
        worker.mute()
      }
    )
  )
  step("the browser freezes the worker of version {string}", (version: string) => {
    browser.workers->Array.forEach(worker =>
      if worker.version === version {
        worker.mute()
      }
    )
    lock.quiet = true
  })
  step("the old worker has had its time", async () => {
    lock.expire()
    await settled()
    await settled()
  })
  // What the next version of the package will say.
  step("the workers speak version {string} of the messages", (wire: string) =>
    browser.wire = Some(wire)
  )
  step("{number} worker(s) should have started", (count: float) =>
    expect(browser.workers->Array.length).toBe(Float.toInt(count))
  )

  step("tab {string} disappears", (name: string) => {
    tab(name).close()
    tabs->Dict.delete(name)
  })

  // A frozen page keeps its state and hears nothing, and no timer of it runs.
  let frozen: dict<tab> = Dict.make()
  let deafen = name => unheard->Dict.set(name, [])
  let listen = async name => {
    let waiting = unheard->Dict.get(name)->Option.getOrThrow
    unheard->Dict.delete(name)
    waiting->Array.forEach(hear => hear())
    await settled()
  }
  step("the replies to tab {string} are held", deafen)
  step("the replies to tab {string} arrive", listen)
  step("tab {string} freezes", (name: string) => {
    deafen(name)
    frozen->Dict.set(name, tab(name))
    tabs->Dict.delete(name)
  })
  step("tab {string} wakes up", (name: string) => {
    tabs->Dict.set(name, frozen->Dict.get(name)->Option.getOrThrow)
    listen(name)
  })

  step("tab {string} sets seen of {string} to {string}", async (
    name: string,
    id: string,
    seen: string,
  ) => {
    tab(name).store.upsert({...row(name, id), seen})
    await settled()
  })
  step("tab {string} sets translation of {string} to {string}", async (
    name: string,
    id: string,
    translation: string,
  ) => {
    tab(name).store.upsert({...row(name, id), translation})
    await settled()
  })
  step("tab {string} edits seen of {string} in place to {string}", async (
    name: string,
    id: string,
    seen: string,
  ) => {
    let card = row(name, id)
    card.seen = seen
    tab(name).store.upsert(card)
    await settled()
  })
  step("tab {string} removes {string}", async (name: string, id: string) => {
    tab(name).store.remove(id)
    await settled()
  })
  step("tab {string} receives", async (name: string, table: array<array<string>>) => {
    tab(name).store.receive.changed(toRecords(table))
    await settled()
  })

  step("tab {string} should show {string}", (name: string, card: string) =>
    expect(tab(name).painted).toContain(card)
  )
  step("tab {string} should not show {string}", (name: string, id: string) =>
    expect(tab(name).painted->Array.some(card => card->String.startsWith(id))).toBe(false)
  )
  step("tab {string} should claim {string}", (name: string, claim: string) =>
    switch tab(name).view {
    | TiliaQuery.Loaded({claim: actual}) => expect((actual :> string)).toBe(claim)
    | _ => throw(Invalid_argument("the deck is not loaded"))
    }
  )
  step("tab {string} should have asked {number} time(s)", (name: string, count: float) =>
    expect(asked->Dict.get(name)->Option.getOr(0)).toBe(Float.toInt(count))
  )
  step("the remote is failing with {string}", (message: string) => papabase._failing(Some(message)))
  step("tab {string} should have been told {string}", (name: string, message: string) =>
    expect(tab(name).errors).toContain(message)
  )
  step("tab {string} writes", async (name: string, table: array<array<string>>) => {
    toRecords(table)->Array.forEach(card => tab(name).store.upsert(card))
    await settled()
  })
  step("tab {string} writes in one transaction", async (
    name: string,
    table: array<array<string>>,
  ) => {
    let {store} = tab(name)
    store.transaction(() => toRecords(table)->Array.forEach(card => store.upsert(card)))
    await settled()
  })
  step("a transaction of tab {string} throws after it writes", async (
    name: string,
    table: array<array<string>>,
  ) => {
    let {store} = tab(name)
    let write = () => toRecords(table)->Array.forEach(card => store.upsert(card))
    expect(throwsItsOwn(store.transaction, write)).toBe(true)
    await settled()
  })
  step("tab {string} should be offline with no data", (name: string) =>
    expect(tab(name).view).toMatchObject(TiliaQuery.NoData({reason: TiliaQuery.Offline}))
  )
  step("tab {string} should have {number} pending", (name: string, count: float) =>
    expect(tab(name).store.status.pending).toBe(Float.toInt(count))
  )
  step("tab {string} should have {number} rejected", (name: string, count: float) =>
    expect(tab(name).store.status.rejected->Array.length).toBe(Float.toInt(count))
  )
  step("tab {string} should have been replaced {number} time(s)", (name: string, count: float) =>
    expect(tab(name).replaced).toBe(Float.toInt(count))
  )

  let first = name => tab(name).store.status.rejected->Array.get(0)->Option.getOrThrow
  step("tab {string} should have the rejection {string}", (name: string, tag: string) =>
    expect(first(name)).toMatchObject({"rejection": tag})
  )
  step("tab {string} discards the rejection", async (name: string) => {
    tab(name).store.discard(first(name))
    await settled()
  })
  step("tab {string} retries the rejection", async (name: string) => {
    tab(name).store.retry(first(name))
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
  step("push {number} should have {string}", (n: float, ids: string) =>
    expect(push.batches->Array.get(n->Float.toInt - 1)).toBe(Some(ids))
  )
  step("the push of {string} should have no base", (id: string) =>
    expect(push.sent->Dict.get(id)->Option.getOrThrow->Rules.opBase).toBe(None)
  )
  step("the next push throws", () => {
    broken := true
    allow()
  })
  step("the remote should have {string}", (card: string) =>
    expect(papabase._select(_ => true)->Array.map(paint)).toContain(card)
  )
  step("the remote should not have {string}", (id: string) =>
    expect(papabase._select(card => card.id === id)->Array.length).toBe(0)
  )

  // ================ Clear

  let clear = name => {
    let tab = tab(name)
    tab.cleared = "asked"
    tab.store.clear()
    ->Promise.thenResolve(() => tab.cleared = "over")
    ->Promise.catch(async _ => tab.cleared = "failed")
    ->ignore
    settled()
  }
  step("tab {string} clears the store", clear)
  step("tab {string} opens the deck and clears the store", (name: string) => {
    openTab(name, "1")->ignore
    clear(name)
  })
  step("the clear of tab {string} should be over", (name: string) =>
    expect(tab(name).cleared).toBe("over")
  )
  step("the clear of tab {string} should not be over", (name: string) =>
    expect(tab(name).cleared).toBe("asked")
  )
  step("the clear of tab {string} should have failed", (name: string) =>
    expect(tab(name).cleared).toBe("failed")
  )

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
  step("local storage should be empty", () =>
    expect(
      dexme.entries._select(entry =>
        !(entry.key->String.startsWith(DexmeKv.prefix("era")))
      )->Array.map(entry => entry.key),
    ).toEqual([])
  )
  step("the browser deletes local storage", () =>
    dexme.entries._select(_ => true)->Array.forEach(entry =>
      dexme.entries.delete(entry.key)->ignore
    )
  )
  step("the app clears the store in the worker", () =>
    (inner.contents->Option.getOrThrow).clear()->ignore
  )
  step("every transaction aborts", () => disk.aborted = true)
  step("transactions succeed again", () => disk.aborted = false)
  step("the worker of version {string} is slow to read the keys", (version: string) =>
    slow->Dict.set(version, [])
  )
  step("the worker of version {string} reads the keys", async (version: string) => {
    let waiting = slow->Dict.get(version)->Option.getOrThrow
    slow->Dict.delete(version)
    waiting->Array.forEach(read => read())
    await settled()
  })
  step("the reads of local storage are held", () => disk.held = Some([]))
  let answer = async () => {
    let held = disk.held->Option.getOrThrow(~message="no read is held")
    (held->Array.shift->Option.getOrThrow(~message="no read is held"))()
    await settled()
  }
  step("the next {number} read(s) of local storage answer", async (count: float) =>
    for _ in 1 to Float.toInt(count) {
      await answer()
    }
  )
  step("the reads of local storage answer", async () => {
    while disk.held->Option.mapOr(0, Array.length) > 0 {
      await answer()
    }
    disk.held = None
    await settled()
  })

  // ================ Kept decks

  let scopes = name => tab(name).store.scopes->Option.getOrThrow(~message="no scopes")
  let act = async f => {
    f()
    await settled()
  }
  step("tab {string} keeps the {string} deck", (name: string, deck: string) =>
    act(() => scopes(name).keep(deck->String.toLowerCase))
  )
  step("tab {string} releases the {string} deck", (name: string, deck: string) =>
    act(() => scopes(name).release(deck->String.toLowerCase))
  )
  step("tab {string} drops the {string} deck", (name: string, deck: string) =>
    act(() => scopes(name).drop(deck->String.toLowerCase))
  )
  // The list travels a moment after the change.
  let claims = async (name, deck, expected) => {
    let claim = () =>
      scopes(name).kept->Dict.get(deck->String.toLowerCase)->Option.map(claim => (claim :> string))
    let turns = ref(0)
    while claim() !== expected && turns.contents < 50 {
      turns := turns.contents + 1
      await Promise.make((resolve, _) => setTimeout(() => resolve(), 5)->ignore)
    }
    expect(claim()).toEqual(expected)
  }
  step("tab {string} should keep {string} as {string}", (name: string, deck, claim: string) =>
    claims(name, deck, Some(claim))
  )
  step("tab {string} should not keep {string}", (name: string, deck: string) =>
    claims(name, deck, None)
  )
  step("tab {string} should already keep no deck", (name: string) =>
    expect(scopes(name).kept->Dict.keysToArray).toEqual([])
  )
  step("tab {string} should have scopes", (name: string) =>
    expect(tab(name).store.scopes !== None).toBe(true)
  )
  step("tab {string} should have no scopes", (name: string) =>
    expect(tab(name).store.scopes === None).toBe(true)
  )
  step("the console of the worker should say {string}", (message: string) =>
    expect(errors).toContain(message)
  )

  step("the lists of kept decks are counted from now", async () => {
    await Promise.make((resolve, _) => setTimeout(() => resolve(), 100)->ignore)
    lists->Dict.keysToArray->Array.forEach(name => lists->Dict.delete(name))
  })
  step("tab {string} should have heard {number} list(s) of kept decks", async (
    name: string,
    count: float,
  ) => {
    await Promise.make((resolve, _) => setTimeout(() => resolve(), 100)->ignore)
    expect(lists->Dict.get(name)->Option.getOr(0)).toBe(Float.toInt(count))
  })

  let at = deck => ((at, _)) => at === deck->String.toLowerCase
  step("the follow of {string} should have opened {number} time(s)", (deck: string, count: float) =>
    expect(decks.opened->Array.filter(at(deck))->Array.length).toBe(Float.toInt(count))
  )
  step("the follow teardown of {string} should have run {number} time(s)", (
    deck: string,
    count: float,
  ) =>
    expect(
      decks.closed->Array.filter(closed => closed === deck->String.toLowerCase)->Array.length,
    ).toBe(Float.toInt(count))
  )
  step("the follow of {string} does not say that it is live", (deck: string) =>
    decks.quiet->Set.add(deck->String.toLowerCase)
  )
  step("the follow of {string} says that it is live", async (deck: string) => {
    let feed = decks.feeds->Array.findLast(feed => feed.deck === deck->String.toLowerCase)
    (feed->Option.getOrThrow).channel.live()
    await settled()
  })
  step("the remote is updated with", (table: array<array<string>>) =>
    toRecords(table)->Array.forEach(card => papabase.upsert(card)->ignore)
  )
}

given1("an {string} training app in a worker", (given, status: string) =>
  world(given, ~scoped=false, status)
)
