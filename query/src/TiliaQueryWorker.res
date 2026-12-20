// One store for every page of an app. The worker runs the engine and the
// store unchanged; what it adds is a wire. Each page keeps an engine of its
// own over a store that only asks, so a page still answers at once and the
// engine still does not know where an answer comes from.

// `Dict` and `Arr` are the shadowing bindings the whole package reads
// through; the shadow is the point.
@@warning("-44")
open TiliaQuerySchema

type port = {
  postMessage: string => unit,
  mutable onmessage: {"data": string} => unit,
  close: unit => unit,
}

type worker = {port: port}

// === The wire

/** What this side of the wire understands. Raise it when a message changes so
 that the other side would read it wrong: see `TECHNICAL.md`. */
let wire = 1

/** A write a page made. With no `value` it is a remove. `base` is the row the
 page showed when the person wrote: the worker may hold a newer one. */
type write<'a> = {id: string, base?: 'a, value?: 'a}

/** The writes that a page made together: one, or all those of a transaction. */
type made<'a> = {wid: string, writes: array<write<'a>>}

type numbered<'a> = {n: int, rejection: TiliaQueryStore.rejection<'a>}

/** What a page asks of the store, and asks again until a worker answers. All can
 be done two times. */
type act = Keep({scope: string}) | Release({scope: string}) | Drop({scope: string}) | Clear

// What brings data has the era that its page knew. The store changes its era at
// each `clear`, and takes nothing from the one before.
type request<'query, 'a> =
  | Find({fid: string, query: 'query})
  | Close({fid: string})
  | Write({era: string, made: made<'a>})
  | Act({era: string, wid: string, act: act})
  | Change({era: string, values: array<'a>})
  | Remove({era: string, ids: array<string>})
  | Retry({n: int})
  | Discard({n: int})
  | Tick
  | Bye

// An era is the time of a `clear`. A worker can come back to an earlier one, when
// storage did not keep the last.
let time = era => era->Float.fromString->Option.getOr(0.0)

type reply<'a> =
  /** First at each connection, and again after each `clear`. A page that does not
   know the number reads nothing else. */
  | Era({wire: int, era: string})
  | Online({online: bool})
  | Answer({fid: string, claim: claim, values: array<'a>})
  | Fail({fid: string, message: string})
  | Changed({values: array<'a>})
  | Removed({ids: array<string>})
  | Status({pending: int, rejected: array<numbered<'a>>})
  | Scopes({kept: dict<claim>})
  | Stored({wid: string})
  /** The end of a `clear`. Not `empty`: storage can still hold something. */
  | Cleared({wid: string, empty: bool})
  | Alive
  | Lost
  | Replaced

// Text, not objects: a row is a reactive proxy, which a structured clone
// refuses, and rows already have to survive a JSON round trip.
@scope("JSON") @val external encode: array<'message> => string = "stringify"
@scope("JSON") @val external decode: string => array<'message> = "parse"

@val external queueMicrotask: (unit => unit) => unit = "queueMicrotask"

// === The worker

type page = {
  port: port,
  /** What closes each open find, with the key it asks for. */
  finds: dict<(string, unit => unit)>,
  mutable heardAt: float,
  mutable known: bool,
}

type host<'query, 'a> = {
  connect: port => unit,
  tick: unit => unit,
  /** Take a write or an act, from a page or from the worker before. */
  take: (request<'query, 'a>, reply<'a> => unit) => unit,
  /** Pass on what the worker after this one says. */
  tell: reply<'a> => unit,
  /** Resolves when nothing of this worker is written any more. */
  replace: (request<'query, 'a> => unit) => promise<unit>,
}

let host = (
  config: TiliaQuery.config<'query, 'a, TiliaQueryStore.t<'a>>,
  ~announce: string => unit,
  ~lost: unit => unit,
): host<'query, 'a> => {
  let now = switch config.now {
  | Some(now) => now
  | None => () => Date.now()
  }
  let key = switch config.key {
  | Some(key) => key
  | None => sortedStringify
  }
  let memory = switch config.expiry {
  | Some({memory}) => memory
  | None => TiliaQueryEngine._expiry.memory
  }

  let pages: array<page> = []

  // What one event causes travels as one message, so a page never shows half
  // of it.
  let queues: Map.t<page, array<reply<'a>>> = Map.make()
  let post = (page, reply) =>
    switch queues->Map.get(page) {
    | Some(queue) => queue->Array.push(reply)
    | None =>
      queues->Map.set(page, [reply])
      queueMicrotask(() =>
        switch queues->Map.get(page) {
        | Some(queue) =>
          queues->Map.delete(page)->ignore
          page.port.postMessage(encode(queue))
        | None => ()
        }
      )
    }
  let broadcast = reply => pages->Array.forEach(page => post(page, reply))

  // Every row the store writes into the engine goes to the pages as well.
  let relayed = (schema, binding: TiliaQueryEngine.binding<'a>) => {
    let (source: TiliaQueryEngine.source<'query, 'a>, store) = config.store(
      schema,
      {
        item: binding.item,
        changed: values => {
          binding.changed(values)
          broadcast(Changed({values: values}))
        },
        removed: ids => {
          binding.removed(ids)
          broadcast(Removed({ids: ids}))
        },
        place: value => {
          binding.place(value)
          broadcast(Changed({values: [value]}))
        },
        clear: binding.clear,
        remember: () => {
          let putBack = binding.remember()
          rows => {
            putBack(rows)
            rows->Map.forEachWithKey((row, rid) =>
              switch row {
              | Some(row) => broadcast(Changed({values: [row]}))
              | None => broadcast(Removed({ids: [rid]}))
              }
            )
          }
        },
        alone: true,
      },
    )
    (source, (store, source.online, binding))
  }

  let (query, (store, online, rows)) = TiliaQuery.make({
    ...config,
    store: relayed,
    onError: (~query, ~message) => {
      switch config.onError {
      | Some(onError) => onError(~query, ~message)
      | None => ()
      }
      let k = key(query)
      pages->Array.forEach(page =>
        page.finds->Dict.forEachWithKey(((asked, _), fid) =>
          if asked === k {
            post(page, Fail({fid, message}))
          }
        )
      )
    },
  })

  // A page acts on the exact record it shows, and an object does not cross
  // the wire: its number does.
  let numbers = WeakMap.make()
  let last = ref(0)
  let numberOf = rejection =>
    switch numbers->WeakMap.get(rejection) {
    | Some(n) => n
    | None =>
      last := last.contents + 1
      numbers->WeakMap.set(rejection, last.contents)->ignore
      last.contents
    }
  let rejectionOf = n => store.status.rejected->Array.find(rejection => numberOf(rejection) === n)
  let status = () => Status({
    pending: store.status.pending,
    rejected: store.status.rejected->Array.map(rejection => {n: numberOf(rejection), rejection}),
  })

  let clearStatus = Tilia.watch(status, broadcast)
  let clearOnline = Tilia.watch(() => online.value, online => broadcast(Online({online: online})))

  let answer = (page, fid, result) =>
    switch result {
    | Loading => ()
    | Loaded({claim, data}) => post(page, Answer({fid, claim, values: data}))
    | NoData({reason: Failed({message})}) => post(page, Fail({fid, message}))
    | NoData(_) => post(page, Answer({fid, claim: Partial, values: []}))
    }

  let letGo = page =>
    page.finds->Dict.forEachWithKey(((_, close), fid) => {
      close()
      page.finds->Dict.delete(fid)
    })

  let forget = page => {
    page.known = false
    letGo(page)
    switch pages->Array.indexOf(page) {
    | -1 => ()
    | i => pages->Array.splice(~start=i, ~remove=1, ~insert=[])
    }
  }

  let replacement = ref(None)

  // No era before the store knows its own, nor while it clears. What arrives then
  // waits here.
  let era = ref(None)
  // Asked before our last `clear`. A later era comes from one that storage lost.
  let past = asked => era.contents->Option.mapOr(true, now => time(asked) < time(now))
  let reading = ref(false)
  let waiting: array<unit => unit> = []
  let rec resume = () =>
    if era.contents !== None && !reading.contents {
      switch waiting->Array.shift {
      | Some(job) =>
        job()
        resume()
      | None => ()
      }
    }
  let inTurn = job => {
    waiting->Array.push(job)
    resume()
  }
  let learn = now => {
    era := Some(now)
    // A `clear` takes the answer of a read away.
    reading := false
    broadcast(Era({wire, era: now}))
    resume()
  }
  let alone = store._alone(now =>
    if replacement.contents === None {
      learn(now)
      announce(now)
    } else if era.contents === None {
      // A `clear` that ends after another worker came. That one says the era.
      learn(now)
    }
  , ~lost)
  let safe = () => alone->Option.mapOr(Promise.resolve(true), ({safe}) => safe())

  // Many changes make one message. While it waits, the list is not read: with
  // many decks, that is too slow to do at each change.
  let grouped = ref(false)
  let clearScopes = ref(() => ())
  let rec watchScopes = (scopes: TiliaQueryStore.scopes) =>
    clearScopes :=
      Tilia.watch(
        () => grouped.contents ? [] : scopes.kept->Dict.entries,
        _ =>
          if !grouped.contents {
            grouped := true
            setTimeout(() => {
              grouped := false
              clearScopes.contents()
              if replacement.contents === None {
                broadcast(Scopes({kept: scopes.kept}))
                watchScopes(scopes)
              }
            }, 50)->ignore
          },
      )
  let scopes = alone->Option.flatMap(({?scopes}) => scopes)
  scopes->Option.forEach(watchScopes)

  // The last `clear` of this worker. A page that asks for one of an era that is
  // over asks how that one ended.
  let cleared = ref(Promise.resolve(true))
  let clear = () => {
    era := None
    // An open find would ask again at once, also for a page that is gone.
    pages->Array.forEach(letGo)
    cleared := store.clear()->Promise.then(async () => true)->Promise.catch(async _ => false)
  }

  // The page had not heard that its last write was refused. This one has it too,
  // takes its rejection away, and starts from the same row, or from none.
  let started = ({?base} as made: write<'a>) => {
    let shown = edited => sortedStringify(Some(edited)) === sortedStringify(base)
    store.status.rejected
    ->Array.findMap(rejection =>
      switch rejection {
      | UpdateFailed({base, edited}) | UpdateConflict({base, edited}) if shown(edited) =>
        Some({...made, base})
      | CreateFailed({edited}) | CreateConflict({edited}) if shown(edited) =>
        Some({...made, base: ?None})
      | _ => None
      }
    )
    ->Option.getOr(made)
  }

  let write = ({id, ?base, ?value}: write<'a>) => {
    let current = rows.item(id)
    switch (base, current) {
    // This worker has not read the row yet. Without it an edit would pass for
    // a create.
    | (Some(base), None) => rows.place(base)
    | _ => ()
    }
    switch value {
    | None => store.remove(id)
    | Some(value) =>
      switch (base, current) {
      // The page may have shown an older row. Only what the person changed is
      // theirs; taken whole, the value would undo what came since.
      | (Some(base), Some(current)) =>
        TiliaQueryStore.takeMembers(
          value,
          current,
          TiliaQueryStore.memberNames([base, value, current])->Array.filter(name =>
            TiliaQueryStore.sameMember(base, value, name)
          ),
        )
      | _ => ()
      }
      store.upsert(value)
    }
  }

  // What a page hears about its writes, and what goes to another worker, keep the
  // order of the writes.
  let order = ref(Promise.resolve())
  let inOrder = job => order := order.contents->Promise.then(job)

  let rec take = (request, answer) =>
    switch (replacement.contents, request) {
    // Another worker has the outbox. Writes and acts go to it until this page
    // reloads; there is nothing left here to read.
    | (Some(forward), _) => inOrder(async () => forward(request))
    | (None, Write({era: asked, made: {wid, writes}})) =>
      let stored = () => answer(Stored({wid: wid}))
      if past(asked) {
        stored()
      } else {
        // The first write of each row starts from what the page showed, the next
        // ones from the write before.
        let first = Set.make()
        let missing = []
        let writes = writes->Array.map(made =>
          if first->Set.has(made.id) {
            made
          } else {
            first->Set.add(made.id)
            let made = started(made)
            if made.base !== None && rows.item(made.id) === None {
              missing->Array.push(made.id)
            }
            made
          }
        )
        let run = () => {
          switch writes {
          | [made] => write(made)
          | _ => store.transaction(() => writes->Array.forEach(write))
          }
          // Not stored: another worker took the storage, and it gets the writes.
          let safe = safe()
          inOrder(async () =>
            if await safe {
              stored()
            } else {
              replacement.contents->Option.forEach(forward => forward(request))
            }
          )
        }
        switch alone {
        // This worker has not read these rows yet, or they left the device.
        | Some({late}) if missing->Array.length > 0 =>
          reading := true
          late(missing, found =>
            if replacement.contents === None {
              found->Array.forEach(row => row->Option.forEach(rows.place))
              run()
            } else {
              take(request, answer)
            }
          )
          // Also after an error of the app: the other requests wait for this one.
          ->Promise.finally(() => {
            reading := false
            resume()
          })
          ->ignore
        | _ => run()
        }
      }
    | (None, Act({wid, era: asked, act: Clear})) =>
      if !past(asked) {
        clear()
      }
      cleared.contents
      ->Promise.then(async empty =>
        if !(await safe()) {
          take(request, answer)
        } else if replacement.contents === None {
          // If not, the worker after this one has the rows in memory: it clears too.
          answer(Cleared({wid, empty}))
        }
      )
      ->ignore
    | (None, Act({wid, era: asked, act})) =>
      switch alone {
      | Some({scopes, settled}) if !past(asked) =>
        switch act {
        | Keep({scope}) => scopes.keep(scope)
        | Release({scope}) => scopes.release(scope)
        | Drop({scope}) => scopes.drop(scope)
        | Clear => ()
        }
        settled()
        ->Promise.then(safe)
        ->Promise.thenResolve(_ =>
          // A store that another worker replaced can have done it too late.
          replacement.contents === None ? answer(Stored({wid: wid})) : take(request, answer)
        )
        ->ignore
      | _ =>
        answer(Stored({wid: wid}))
        if scopes === None {
          Console.error(
            "`keep`, `release` and `drop` need `scopes` in the configuration of the store",
          )
        }
      }
    | _ => ()
    }

  let serve = (page, request) =>
    switch request {
    | Write(_) | Act(_) => take(request, reply => post(page, reply))
    | _ if replacement.contents !== None => ()
    | Find({fid, query: asked}) =>
      let read = () => query.array(asked)
      let close = Tilia.watch(read, result => answer(page, fid, result))
      page.finds->Dict.set(fid, (key(asked), close))
      answer(page, fid, read())
    | Close({fid}) =>
      switch page.finds->Dict.get(fid) {
      | Value((_, close)) =>
        close()
        page.finds->Dict.delete(fid)
      | Null | Undefined => ()
      }
    | Change({era: asked}) | Remove({era: asked}) if past(asked) => ()
    | Change({values}) => store.receive.changed(values)
    | Remove({ids}) => store.receive.removed(ids)
    | Retry({n}) => rejectionOf(n)->Option.forEach(store.retry)
    | Discard({n}) => rejectionOf(n)->Option.forEach(store.discard)
    | Tick => ()
    | Bye => forget(page)
    }

  let handle = (page, request) => {
    page.heardAt = now()
    switch request {
    | _ if !page.known => post(page, Lost)
    | Tick => post(page, Alive)
    | _ => inTurn(() => serve(page, request))
    }
  }

  {
    connect: port =>
      inTurn(() => {
        let page = {port, finds: Dict.make(), heardAt: now(), known: true}
        pages->Array.push(page)
        era.contents->Option.forEach(era => post(page, Era({wire, era})))
        if replacement.contents === None {
          post(page, Online({online: online.value}))
          post(page, status())
          scopes->Option.forEach(({kept}) => post(page, Scopes({kept: kept})))
        } else {
          post(page, Replaced)
        }
        port.onmessage = message =>
          decode(message["data"])->Array.forEach(request => handle(page, request))
      }),
    tick: () =>
      if replacement.contents === None {
        query.tick()
        // A page that closes says nothing. One that only slept is told it was
        // forgotten, and asks again.
        let limit = now() - memory
        pages->Array.filter(page => page.heardAt < limit)->Array.forEach(forget)
      },
    take: (request, answer) => inTurn(() => take(request, answer)),
    tell: reply =>
      switch reply {
      | Era({era}) => learn(era)
      | _ => broadcast(reply)
      },
    replace: async forward => {
      replacement := Some(forward)
      clearStatus()
      clearOnline()
      clearScopes.contents()
      pages->Array.forEach(letGo)
      query.dispose()
      broadcast(Replaced)
      (await cleared.contents)->ignore
      switch alone {
      | Some({stop}) => await stop()
      | None => ()
      }
    },
  }
}

type channel = {
  @as("postMessage") say: string => unit,
  @as("onmessage") mutable hear: {"data": string} => unit,
}
@new external channel: string => channel = "BroadcastChannel"

let onConnect: (port => unit) => unit = %raw(`
function onConnect(connect) {
  globalThis.onconnect = (event) => connect(event.ports[0]);
}`)

/** Take the name from whoever has it. `taken` runs once it is ours, `lost` if
 another worker steals it. Answers with what gives it up. The one that has it ends
 its work first: a `clear` of 10,000 rows can take 2.4 s. One that the browser froze
 never answers, so its name is stolen after 5 s. */
let own: (string, unit => unit, unit => unit) => unit => unit = %raw(`
function own(name, taken, lost) {
  let held = false, free;
  const limit = new AbortController();
  const ask = (options) =>
    navigator.locks.request(name, options, () => {
      held = true;
      clearTimeout(timer);
      taken();
      return new Promise((resolve) => (free = resolve));
    });
  const timer = setTimeout(() => limit.abort(), 5000);
  ask({signal: limit.signal})
    .catch((error) => held ? Promise.reject(error) : ask({steal: true}))
    .catch(lost);
  return () => free();
}`)

/** What two workers of one app say to each other. They can be of different
 versions, and hear each other only with the same `wire`. */
type relay<'a> =
  | Forward({era: string, made: made<'a>})
  | Ask({era: string, wid: string, act: act})
  | Kept({wid: string})
  | Ended({wid: string, empty: bool})
  | Now({era: string})

let serve = (config, ~name) => {
  let hosted = ref(None)
  let gone = ref(false)
  let early: array<port> = []
  onConnect(port =>
    switch hosted.contents {
    | Some(host) => host.connect(port)
    | None => early->Array.push(port)
    }
  )
  let name = `@tilia/query ${name}`
  // Every version knows this one: whatever it says, the worker that has the name
  // gives it up.
  let leave = channel(name)
  let relay = channel(`${name} ${wire->Int.toString}`)
  let say = said => relay.say(encode([said]))
  let listen = hear => relay.hear = message => decode(message["data"])->Array.forEach(hear)
  let lost = ref(() => ())
  // Built only once the name is ours: building reads the outbox, and the
  // worker it belonged to must have stopped sending it.
  let taken = () => {
    let announced = ref(false)
    let host = host(
      config,
      ~announce=era => {
        announced := true
        say(Now({era: era}))
      },
      ~lost=() => lost.contents(),
    )
    let answer = reply =>
      switch reply {
      | Stored({wid}) => say(Kept({wid: wid}))
      | Cleared({wid, empty}) => say(Ended({wid, empty}))
      | _ => ()
      }
    listen(said =>
      switch said {
      // At the first `Now`, an old page sends again all that has no answer. Taken
      // before it, a write would go over one that the page made later.
      | Forward(_) | Ask(_) if !announced.contents => ()
      | Forward({era, made}) => host.take(Write({era, made}), answer)
      | Ask({era, wid, act}) => host.take(Act({era, wid, act}), answer)
      | Kept(_) | Ended(_) | Now(_) => ()
      }
    )
    hosted := Some(host)
    early->Array.forEach(host.connect)
  }
  let leaveIt = async () =>
    switch hosted.contents {
    | Some(host) if !gone.contents =>
      gone := true
      listen(said =>
        switch said {
        | Kept({wid}) => host.tell(Stored({wid: wid}))
        | Ended({wid, empty}) => host.tell(Cleared({wid, empty}))
        | Now({era}) => host.tell(Era({wire, era}))
        | Forward(_) | Ask(_) => ()
        }
      )
      await host.replace(request =>
        switch request {
        | Write({era, made}) => say(Forward({era, made}))
        | Act({era, wid, act}) => say(Ask({era, wid, act}))
        | _ => ()
        }
      )
    | _ => ()
    }
  lost := (() => leaveIt()->ignore)
  leave.say("leave")
  // Asked while it waits for the name itself, it leaves as soon as it has it.
  let asked = ref(false)
  let free = ref(() => ())
  let go = () =>
    if asked.contents && hosted.contents !== None && !gone.contents {
      leaveIt()->Promise.thenResolve(() => free.contents())->ignore
    }
  leave.hear = _ => {
    asked := true
    go()
  }
  free :=
    own(
      name,
      () => {
        taken()
        go()
      },
      () => leaveIt()->ignore,
    )
  () => hosted.contents->Option.forEach(host => host.tick())
}

// === The page

type find<'query, 'a> = {
  query: 'query,
  channel: Channel.find<'a>,
  /** The worker said `fresh`: it keeps the answer so, as a live source does. */
  mutable live: bool,
}

/** An act that no worker answered yet. A `clear` keeps the era it was asked in,
 so it never deletes what came after another one. */
type asked = {wid: string, mutable era: option<string>, act: act, settle: bool => unit}

let shared = (start: unit => worker, ~replaced: unit => unit=() => ()) =>
  (schema: schema<'query, 'a>, binding: TiliaQueryEngine.binding<'a>) => {
    let {id, matches, _} = schema
    let (online, setOnline) = Tilia.signal(TiliaQueryStore.online().value)

    // Unique across pages: after a replacement, two of them can reach one
    // worker through another.
    let prefix = Math.random()->Float.toString
    let last = ref(0)
    let next = () => {
      last := last.contents + 1
      `${prefix} ${last.contents->Int.toString}`
    }

    let finds: dict<find<'query, 'a>> = Dict.make()
    let (held, setHeld) = Tilia.signal(0)
    // Writes the worker has not said it holds, oldest first. They stand over
    // whatever it says meanwhile, and go again if it stops.
    let sent: array<made<'a>> = []
    let writes = () => sent->Array.flatMap(({writes}) => writes)
    let count = () => setHeld(writes()->Array.length)
    let letGo = (made: made<'a>) => {
      sent->Array.splice(~start=sent->Array.indexOf(made), ~remove=1, ~insert=[])
      count()
    }
    // The transaction that runs, with each row it wrote as it was before.
    let running: ref<option<(made<'a>, Map.t<string, option<'a>>)>> = ref(None)
    // What it said meanwhile about those rows: one row, or none if it went.
    let later: dict<array<'a>> = Dict.make()
    let acts: array<asked> = []
    // Deliveries from before the first word of a worker.
    let early: array<string => request<'query, 'a>> = []

    // The era this page knows: none before the first word of a worker.
    let era = ref(None)
    let (kept, setKept) = Tilia.signal(Dict.make())

    let (queued, setQueued) = Tilia.signal(0)
    let status: TiliaQueryStore.status<'a> = Tilia.tilia({
      TiliaQueryStore.pending: Tilia.computed(() => held.value + queued.value),
      rejected: [],
    })
    let numbers = ref(WeakMap.make())

    let port: ref<option<port>> = ref(None)
    let silent = ref(false)
    // This connection said its era. Before that the page asks nothing: the worker
    // can be of another version.
    let greeted = ref(false)
    let old = ref(false)

    let send = request =>
      switch port.contents {
      | Some(port) => port.postMessage(encode([request]))
      | None => ()
      }

    let tell = (request: string => request<'query, 'a>) =>
      if greeted.contents {
        era.contents->Option.forEach(era => send(request(era)))
      }
    let sendWrite = made => tell(era => Write({era, made}))
    let sendAct = ({wid, act} as asked) =>
      tell(now => {
        let era = asked.era->Option.getOr(now)
        asked.era = Some(era)
        Act({era, wid, act})
      })
    let deliver = request =>
      if greeted.contents {
        tell(request)
      } else {
        early->Array.push(request)
      }

    let writing = rid => writes()->Array.some(write => write.id === rid)

    let overlay = (query, values) => writes()->Arr.reduce((values, {id: wid, ?value}) => {
        let others = values->Array.filter(v => id(v) !== wid)
        switch (value, binding.item(wid)) {
        // The live row, so a kept reference survives the answer.
        | (Some(_), Some(row)) if matches(query, row) =>
          others->Array.length === values->Array.length
            ? values->Array.concat([row])
            : values->Array.map(v => id(v) === wid ? row : v)
        | _ => others
        }
      }, values)

    let settle = (rid, rows) =>
      switch rows {
      | [] => binding.removed([rid])
      | rows => binding.changed(rows)
      }

    let settled = (wid, empty) =>
      acts
      ->Array.find(asked => asked.wid === wid)
      ->Option.forEach(asked => {
        acts->Array.splice(~start=acts->Array.indexOf(asked), ~remove=1, ~insert=[])
        asked.settle(empty)
      })

    let stored = wid => {
      settled(wid, true)
      sent
      ->Array.find(made => made.wid === wid)
      ->Option.forEach(made => {
        letGo(made)
        made.writes->Array.forEach(({id}) =>
          if !writing(id) {
            switch later->Dict.get(id) {
            | Value(rows) =>
              later->Dict.delete(id)
              settle(id, rows)
            | Null | Undefined => ()
            }
          }
        )
      })
    }

    let rejected = (list: array<numbered<'a>>) => {
      let shown = status.rejected->Array.copy
      let records = list->Array.map(({n, rejection}) =>
        switch shown->Array.find(record => numbers.contents->WeakMap.get(record) === Some(n)) {
        | Some(record) => record
        | None => rejection
        }
      )
      status.rejected->Array.splice(
        ~start=0,
        ~remove=status.rejected->Array.length,
        ~insert=records,
      )
      list->Array.forEachWithIndex(({n}, i) =>
        status.rejected
        ->Array.get(i)
        ->Option.forEach(record => numbers.contents->WeakMap.set(record, n)->ignore)
      )
    }

    let dropWrites = () => {
      sent->Array.splice(~start=0, ~remove=sent->Array.length, ~insert=[])
      later->Dict.clear
      setHeld(0)
    }

    // The store was cleared. What this page still holds is of before. An act has
    // its own era.
    let forget = () => {
      dropWrites()
      early->Array.splice(~start=0, ~remove=early->Array.length, ~insert=[])
      // An old worker says nothing more about these.
      setQueued(0)
      rejected([])
      setKept(Dict.make())
      binding.clear()
    }

    // At each connection, after a `clear`, and for an old tab when the worker of
    // the new version starts. What has no answer yet is sent again.
    let greet = now => {
      let before = era.contents
      let first = !greeted.contents
      era := Some(now)
      greeted := true
      if before->Option.mapOr(false, before => time(now) > time(before)) {
        forget()
      }
      if first {
        finds->Dict.forEachWithKey(({query}, fid) => send(Find({fid, query})))
      }
      sent->Array.forEach(sendWrite)
      acts->Array.forEach(sendAct)
      early->Array.forEach(tell)
      early->Array.splice(~start=0, ~remove=early->Array.length, ~insert=[])
    }

    let rec open_ = () => {
      switch port.contents {
      | Some(port) =>
        port.onmessage = _ => ()
        port.postMessage(encode([Bye]))
        port.close()
      | None => ()
      }
      greeted := false
      silent := false
      // Another worker counts its own rejections.
      numbers := WeakMap.make()
      let opened = start().port
      port := Some(opened)
      opened.onmessage = message =>
        Tilia.batch(() =>
          decode(message["data"])->Array.forEach(reply =>
            // A reply can close the port.
            if port.contents === Some(opened) {
              receive(reply)
            }
          )
        )
    }
    and receive = reply =>
      switch reply {
      | Era({wire: theirs, era}) if theirs === wire => greet(era)
      // A worker of another version: what this page has not sent waits in it.
      | Era(_) =>
        port.contents->Option.forEach(port => port.close())
        port := None
        greeted := false
        receive(Replaced)
      | Online({online}) => setOnline(online)
      | Answer({fid, claim, values}) =>
        switch finds->Dict.get(fid) {
        | Value(find) =>
          let values = overlay(find.query, values)
          switch claim {
          | Fresh =>
            find.live = true
            find.channel.live(values)
          // No longer kept fresh: the engine lowers the claim and asks again.
          | Local if find.live => find.channel.end()
          | Local => find.channel.local(values)
          | Partial => find.channel.partial(values)
          }
        | Null | Undefined => ()
        }
      | Fail({fid, message}) =>
        switch finds->Dict.get(fid) {
        | Value({channel}) => channel.fail(message)
        | Null | Undefined => ()
        }
      | Changed({values}) =>
        values->Array.forEach(value =>
          if writing(id(value)) {
            later->Dict.set(id(value), [value])
          } else {
            binding.changed([value])
          }
        )
      | Removed({ids}) =>
        ids->Array.forEach(rid =>
          if writing(rid) {
            later->Dict.set(rid, [])
          } else {
            binding.removed([rid])
          }
        )
      | Status({pending, rejected: list}) =>
        setQueued(pending)
        rejected(list)
      | Scopes({kept}) => setKept(kept)
      | Stored({wid}) => stored(wid)
      | Cleared({wid, empty}) => settled(wid, empty)
      | Alive => silent := false
      | Lost => open_()
      | Replaced =>
        old := true
        replaced()
      }

    open_()

    let add = (made: made<'a>, write) => {
      made.writes->Array.push(write)
      count()
    }
    let write = (rid, ~base=?, ~value=?, show) =>
      Tilia.batch(() => {
        let write = {id: rid, ?base, ?value}
        switch running.contents {
        | Some((made, rows)) =>
          if !(rows->Map.has(rid)) {
            rows->Map.set(rid, binding.item(rid))
          }
          show()
          add(made, write)
        | None =>
          show()
          let made = {wid: next(), writes: []}
          sent->Array.push(made)
          add(made, write)
          sendWrite(made)
        }
      })

    // One message, at the end. An exception takes the rows back.
    let transaction = job =>
      if running.contents !== None {
        job()
      } else {
        let thrown = ref(None)
        Tilia.batch(() => {
          let made = {wid: next(), writes: []}
          let rows = Map.make()
          let putBack = binding.remember()
          sent->Array.push(made)
          running := Some((made, rows))
          thrown := TiliaQueryStore.attempt(job)
          running := None

          // A `clear` takes it away.
          if sent->Array.includes(made) {
            if thrown.contents !== None {
              letGo(made)
              putBack(rows)
            } else if made.writes->Array.length > 0 {
              sendWrite(made)
            } else {
              letGo(made)
            }
          }
        })
        TiliaQueryStore.rethrow(thrown.contents)
      }

    let ask = (act, settle) => {
      let asked = {wid: next(), era: None, act, settle}
      acts->Array.push(asked)
      sendAct(asked)
    }
    let choose = act => ask(act, _ => ())

    let upsert = value => {
      let value = Tilia.tilia(value)
      let rid = id(value)
      let base = switch binding.item(rid) {
      // Edited in place, the row is its own base: the worker's stands.
      | Some(row) if row !== value => Some(TiliaQueryStore.snapshot(row))
      | _ => None
      }
      write(rid, ~base?, ~value=TiliaQueryStore.snapshot(value), () => binding.place(value))
    }

    let remove = rid => {
      let base = binding.item(rid)->Option.map(TiliaQueryStore.snapshot)
      write(rid, ~base?, () => binding.removed([rid]))
    }

    let numbered = (rejection, request) =>
      numbers.contents->WeakMap.get(rejection)->Option.forEach(n => send(request(n)))

    (
      {
        TiliaQueryEngine.online,
        find: (query, channel) => {
          let fid = next()
          finds->Dict.set(fid, {query, channel, live: false})
          channel.finally(() => {
            finds->Dict.delete(fid)
            if greeted.contents {
              send(Close({fid: fid}))
            }
          })
          if greeted.contents {
            send(Find({fid, query}))
          }
        },
        forget: _ => (),
        tick: () =>
          if !old.contents {
            // No word since the last heartbeat: the browser stopped it.
            if silent.contents {
              open_()
            }
            silent := true
            send(Tick)
          },
        dispose: () => {
          send(Bye)
          port.contents->Option.forEach(port => port.close())
          port := None
        },
      },
      {
        TiliaQueryStore.upsert,
        remove,
        transaction,
        receive: {
          changed: values => deliver(era => Change({era, values})),
          removed: ids => deliver(era => Remove({era, ids})),
        },
        status,
        retry: rejection => numbered(rejection, n => Retry({n: n})),
        discard: rejection => numbered(rejection, n => Discard({n: n})),
        scopes: Tilia.tilia({
          TiliaQueryStore.kept: Tilia.lift(kept),
          keep: scope => choose(Keep({scope: scope})),
          release: scope => choose(Release({scope: scope})),
          drop: scope => choose(Drop({scope: scope})),
        }),
        clear: async () => {
          let empty = Promise.make((resolve, _) => ask(Clear, resolve))
          // No worker has these yet, and the next one would send them first.
          dropWrites()
          if !(await empty) {
            JsError.throwWithMessage("storage can still hold what was to be cleared")
          }
        },
        // The storage belongs to the store of the worker.
        _alone: (_, ~lost as _=?) => None,
      },
    )
  }
