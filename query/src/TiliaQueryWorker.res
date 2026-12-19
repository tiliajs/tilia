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

/** A write a page made. With no `value` it is a remove. `base` is the row the
 page showed when the person wrote: the worker may hold a newer one. */
type write<'a> = {wid: string, id: string, base?: 'a, value?: 'a}

type numbered<'a> = {n: int, rejection: TiliaQueryStore.rejection<'a>}

type request<'query, 'a> =
  | Find({fid: string, query: 'query})
  | Close({fid: string})
  | Write({write: write<'a>})
  | Change({values: array<'a>})
  | Remove({ids: array<string>})
  | Retry({n: int})
  | Discard({n: int})
  | Tick
  | Bye

type reply<'a> =
  | Online({online: bool})
  | Answer({fid: string, claim: claim, values: array<'a>})
  | Fail({fid: string, message: string})
  | Changed({values: array<'a>})
  | Removed({ids: array<string>})
  | Status({pending: int, rejected: array<numbered<'a>>})
  | Stored({wid: string})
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

type host<'a> = {
  connect: port => unit,
  tick: unit => unit,
  write: write<'a> => unit,
  stored: string => unit,
  replace: (write<'a> => unit) => unit,
}

let host = (
  config: TiliaQuery.config<'query, 'a, TiliaQueryStore.t<'a>>,
): host<'a> => {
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
  let clearOnline = Tilia.watch(
    () => online.value,
    online => broadcast(Online({online: online})),
  )

  let answer = (page, fid, result) =>
    switch result {
    | Loading => ()
    | Loaded({claim, data}) => post(page, Answer({fid, claim, values: data}))
    | NoData({reason: Failed({message})}) => post(page, Fail({fid, message}))
    | NoData(_) => post(page, Answer({fid, claim: Partial, values: []}))
    }

  let forget = page => {
    page.known = false
    page.finds->Dict.forEach(((_, close)) => close())
    switch pages->Array.indexOf(page) {
    | -1 => ()
    | i => pages->Array.splice(~start=i, ~remove=1, ~insert=[])
    }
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

  let replacement = ref(None)

  let serve = (page, request) =>
    switch request {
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
    | Write({write: made}) =>
      write(made)
      post(page, Stored({wid: made.wid}))
    | Change({values}) => store.receive.changed(values)
    | Remove({ids}) => store.receive.removed(ids)
    | Retry({n}) => rejectionOf(n)->Option.forEach(store.retry)
    | Discard({n}) => rejectionOf(n)->Option.forEach(store.discard)
    | Tick => post(page, Alive)
    | Bye => forget(page)
    }

  let handle = (page, request) => {
    page.heardAt = now()
    switch replacement.contents {
    // Another worker has the outbox. Writes go to it until this page reloads;
    // there is nothing left here to read.
    | Some(forward) =>
      switch request {
      | Write({write}) => forward(write)
      | Tick => post(page, Alive)
      | _ => ()
      }
    | None =>
      if page.known {
        serve(page, request)
      } else {
        post(page, Lost)
      }
    }
  }

  {
    connect: port => {
      let page = {port, finds: Dict.make(), heardAt: now(), known: true}
      pages->Array.push(page)
      if replacement.contents === None {
        post(page, Online({online: online.value}))
        post(page, status())
      } else {
        post(page, Replaced)
      }
      port.onmessage = message =>
        decode(message["data"])->Array.forEach(request => handle(page, request))
    },
    tick: () =>
      if replacement.contents === None {
        query.tick()
        // A page that closes says nothing. One that only slept is told it was
        // forgotten, and asks again.
        let limit = now() - memory
        pages->Array.filter(page => page.heardAt < limit)->Array.forEach(forget)
      },
    write,
    stored: wid => broadcast(Stored({wid: wid})),
    replace: forward => {
      replacement := Some(forward)
      clearStatus()
      clearOnline()
      pages->Array.forEach(page => page.finds->Dict.forEach(((_, close)) => close()))
      query.dispose()
      broadcast(Replaced)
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

/** Take the name from whoever has it. `taken` runs once it is ours, `lost`
 when a later worker takes it in turn. */
let own: (string, unit => unit, unit => unit) => unit = %raw(`
function own(name, taken, lost) {
  navigator.locks
    .request(name, {steal: true}, () => {
      taken();
      return new Promise(() => {});
    })
    .catch(lost);
}`)

/** What two workers of one app say to each other. */
type relay<'a> =
  | Forward({write: write<'a>})
  | Kept({wid: string})

let serve = (config, ~name) => {
  let hosted = ref(None)
  let early: array<port> = []
  onConnect(port =>
    switch hosted.contents {
    | Some(host) => host.connect(port)
    | None => early->Array.push(port)
    }
  )
  let name = `@tilia/query ${name}`
  let relay = channel(name)
  // Built only once the name is ours: building reads the outbox, and the
  // worker it belonged to must have stopped sending it.
  let taken = () => {
    let host = host(config)
    relay.hear = message =>
      decode(message["data"])->Array.forEach(said =>
        switch said {
        | Forward({write}) =>
          host.write(write)
          relay.say(encode([Kept({wid: write.wid})]))
        | Kept(_) => ()
        }
      )
    hosted := Some(host)
    early->Array.forEach(host.connect)
  }
  let lost = () =>
    hosted.contents->Option.forEach(host => {
      relay.hear = message =>
        decode(message["data"])->Array.forEach(said =>
          switch said {
          | Kept({wid}) => host.stored(wid)
          | Forward(_) => ()
          }
        )
      host.replace(write => relay.say(encode([Forward({write: write})])))
    })
  own(name, taken, lost)
  () => hosted.contents->Option.forEach(host => host.tick())
}

// === The page

type find<'query, 'a> = {
  query: 'query,
  channel: Channel.find<'a>,
  /** The worker said `fresh`: it keeps the answer so, as a live source does. */
  mutable live: bool,
}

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
    // Writes the worker has not said it holds, oldest first. They stand over
    // whatever it says meanwhile, and go again if it stops.
    let writes: array<write<'a>> = []
    // What it said meanwhile about those rows: one row, or none if it went.
    let later: dict<array<'a>> = Dict.make()

    let (held, setHeld) = Tilia.signal(0)
    let (queued, setQueued) = Tilia.signal(0)
    let status: TiliaQueryStore.status<'a> = Tilia.tilia({
      TiliaQueryStore.pending: Tilia.computed(() => held.value + queued.value),
      rejected: [],
    })
    let numbers = ref(WeakMap.make())

    let port: ref<option<port>> = ref(None)
    let silent = ref(false)
    let old = ref(false)

    let send = request =>
      switch port.contents {
      | Some(port) => port.postMessage(encode([request]))
      | None => ()
      }

    let writing = rid => writes->Array.some(write => write.id === rid)

    let overlay = (query, values) =>
      writes->Arr.reduce((values, {id: wid, ?value}) => {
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

    let stored = wid => {
      switch writes->Array.find(write => write.wid === wid) {
      | None => ()
      | Some(write) =>
        writes->Array.splice(~start=writes->Array.indexOf(write), ~remove=1, ~insert=[])
        setHeld(writes->Array.length)
        if !writing(write.id) {
          switch later->Dict.get(write.id) {
          | Value(rows) =>
            later->Dict.delete(write.id)
            settle(write.id, rows)
          | Null | Undefined => ()
          }
        }
      }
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

    let rec open_ = () => {
      switch port.contents {
      | Some(port) =>
        port.onmessage = _ => ()
        port.postMessage(encode([Bye]))
        port.close()
      | None => ()
      }
      // Another worker counts its own rejections.
      numbers := WeakMap.make()
      let opened = start().port
      port := Some(opened)
      opened.onmessage = message =>
        Tilia.batch(() => decode(message["data"])->Array.forEach(receive))
      writes->Array.forEach(write => send(Write({write: write})))
      finds->Dict.forEachWithKey(({query}, fid) => send(Find({fid, query})))
    }
    and receive = reply =>
      switch reply {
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
      | Stored({wid}) => stored(wid)
      | Alive => silent := false
      | Lost => open_()
      | Replaced =>
        old := true
        replaced()
      }

    open_()

    let write = (rid, base, value) => {
      let write = {wid: next(), id: rid, ?base, ?value}
      writes->Array.push(write)
      setHeld(writes->Array.length)
      send(Write({write: write}))
    }

    let upsert = value => {
      let value = Tilia.tilia(value)
      let rid = id(value)
      let base = switch binding.item(rid) {
      // Edited in place, the row is its own base: the worker's stands.
      | Some(row) if row !== value => Some(TiliaQueryStore.snapshot(row))
      | _ => None
      }
      Tilia.batch(() => {
        binding.place(value)
        write(rid, base, Some(TiliaQueryStore.snapshot(value)))
      })
    }

    let remove = rid => {
      let base = binding.item(rid)->Option.map(TiliaQueryStore.snapshot)
      Tilia.batch(() => {
        binding.removed([rid])
        write(rid, base, None)
      })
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
            send(Close({fid: fid}))
          })
          send(Find({fid, query}))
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
        receive: {
          changed: values => send(Change({values: values})),
          removed: ids => send(Remove({ids: ids})),
        },
        status,
        retry: rejection => numbered(rejection, n => Retry({n: n})),
        discard: rejection => numbered(rejection, n => Discard({n: n})),
      },
    )
  }
