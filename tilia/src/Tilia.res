module Reflect = {
  external get: ('a, string) => 'b = "Reflect.get"
  external maybeGet: ('a, string) => nullable<'b> = "Reflect.get"
  external set: ('a, string, 'b) => bool = "Reflect.set"
  external deleteProperty: ('a, string) => bool = "Reflect.deleteProperty"
  external ownKeys: 'a => 'b = "Reflect.ownKeys"
}

let raise: string => 'a = %raw(`function (message) {
  throw new Error(message)
}`)

let reraise: 'a => 'b = %raw(`function (e) {
  console.error("Reraising exception after flush");
  throw e
}`)

let rethrow: 'a => 'b = %raw(`function (e) {
  throw e
}`)

%%raw(`
function cleanTrace(stack) {
  if (typeof stack !== "string") return stack;

  const cleaned = ["Exception thrown in computed or observe"];
  let collapsing = false;

  for (const line of stack.split("\n")) {
    if (/src\/Tilia\.mjs:\d+:\d+/.test(line)) {
      if (!collapsing) {
        cleaned.push("    [... tilia internals]");
        collapsing = true;
      }
    } else {
      cleaned.push(line);
      collapsing = false;
    }
  }

  return cleaned.join("\n");
}`)

module Proxy = {
  @new external make: ('a, 'b) => 'c = "Proxy"
}

let symbol: string => string = %raw(`
function(s) {
  return Symbol.for('tilia:' + s);
}
`)

let defaultGc = 50

// Called when something changes in the index (added or removed keys)
let indexKey = symbol("indexKey")
// Used to get meta information (mostly for stats)
let metaKey = symbol("metaKey")
// Mark a function as being a compute value
let dynamicKey = symbol("dynamicKey")
// Default context
let ctxKey = symbol("ctx")

type compute<'a> = {mutable rebuild: unit => 'a}

type source<'a, 'ignored> = {
  source: ('a, 'a => unit) => 'ignored,
  value: 'a,
}

type store<'a> = {store: ('a => unit) => 'a}

type dynamic<'a, 'b> =
  | Computed(unit => 'a)
  | Source(source<'a, 'b>)
  | Store(store<'a>)
  | Compiled(compute<'a>)

module Typeof = {
  external array: 'a => bool = "Array.isArray"
  external int: 'a => int = "%identity"

  let proxiable: 'a => bool = %raw(`
function(v) {
  if ( typeof v === 'object' && v !== null) {
    const proto = Object.getPrototypeOf(v)
    return proto === Object.prototype || proto === Array.prototype || proto === null
  }
  return false;
}
  `)

  let dynamic: 'a => nullable<dynamic<'a, 'b>> = %raw(`
function(v) {
  return typeof v === 'object' && v !== null && v[dynamicKey] ? v : undefined;
}
  `)
}

module Object = {
  type descriptor<'a> = {writable: bool, enumerable: bool, configurable: bool, value: 'a}
  external hasOwn: ('a, string) => bool = "Object.hasOwn"
  external keys: 'a => array<string> = "Object.keys"
  external getOwnPropertyDescriptor: ('a, string) => nullable<descriptor<'b>> =
    "Object.getOwnPropertyDescriptor"
  let readonly: ('a, string) => bool = (o, k) => {
    switch getOwnPropertyDescriptor(o, k) {
    | Value(d) => d.writable === false
    | _ => false
    }
  }
  external defineProperty: ('a, string, descriptor<'b>) => unit = "Object.defineProperty"
}

module Dict = {
  type t<'a>
  @new external make: unit => t<'a> = "Map"
  @send external get: (t<'a>, string) => nullable<'a> = "get"
  @send external set: (t<'a>, string, 'b) => unit = "set"
  @send external delete: (t<'a>, string) => unit = "delete"
}

module Queue = {
  // Empties the queue
  let take: array<'a> => array<'a> = %raw(`queue => queue.splice(0)`)
  // A root made by tilia 6.0.5 in the same page has no such queue.
  let filled: array<'a> => bool = %raw(`queue => queue?.length > 0`)
}

type dict<'a> = Dict.t<'a>
type error

// Controls of an installed computed value, kept per key.
type handle = {
  // Tear down the compute; `true` also resets the value so the next read
  // rebuilds it.
  clear: bool => unit,
  // Rebuild a pruned compute; notify if the value changed.
  warm: unit => unit,
}

type state =
  | Pristine // Hasn't changed since value read.
  | Changed // Value changed and has been notified.
  | Cleared // No more observer registered: cleared.

type rec observer = {
  // We set root in the observer so that most methods do not need to
  // be recreated in the tilia context.
  root: root,
  // Function to call on notify.
  notify: unit => unit,
  // What this observer is observing (a list of watchers)
  observing: observing,
  // Where it waits for the next flush: root.expired, or root.stale
  queue: array<observer>,
  mutable waiting: bool,
}
// Observed key => watchers
and observed = dict<watchers>
// Who to notify on change
and observers = Set.t<observer>
// Observers observing a given key in an object/array. We
// are mainly interested in the 'observers' set but we need
// the other attributes like state/key/observed to manage edge
// cases.
and watchers = {
  mutable state: state,
  // Tracked key in parent
  key: string,
  // Parent tracking
  observed: observed,
  // Set of observers to notify on change.
  observers: observers,
  // Per-key handles of installed computed values.
  // Stored here so _clear can trigger back-propagation and _ready can warm
  // a pruned compute without creating a closure per computed.
  computes: dict<handle>,
}
and gc = {
  mutable active: Set.t<watchers>,
  mutable quarantine: Set.t<watchers>,
  threshold: int,
}
and root = {
  mutable observer: nullable<observer>,
  // Observers to notify on next flush
  expired: array<observer>,
  // Computed values to rebuild before the next observer runs
  stale: array<observer>,
  // If set to true, wait for end of batch before flush
  mutable lock: bool,
  mutable error: nullable<error>,
  id: float,
  // Garbage collection handling
  gc: gc,
}

// List of watchers to which the the observer should add itself on ready
and observing = array<watchers>

let setError: (root, 'a) => unit = %raw(`function (root, e) {
  // The flush throws the first error.
  root.error ??= e;
  // A console that throws must not stop the flush.
  try { console.error(e?.stack ? cleanTrace(e.stack) : e) } catch {}
}`)

/** Per-proxy reactive state. Same JS object as [node] after [target] is set (see [proxify]). */
type rec meta<'a> = {
  /** Backing object or array (not the Proxy). */
  target: 'a,
  /** Scheduler root: active observer, batch lock, GC, errors. */
  root: root,
  /** Watchers per string key; [indexKey] tracks ownKeys / array length. */
  observed: dict<watchers>,
  /** Cached child branch meta (nested proxies keyed by property name). */
  proxied: dict<meta<'a>>,
  /** Per-key handles of installed computed values. */
  computes: dict<handle>,
  /** The Proxy wrapping [target]. */
  mutable proxy: 'a,
}

/** Fields closed over by Proxy handlers before [target] and [proxy] exist on the object. */
type node<'c> = {
  /** See [meta.root]. */
  root: root,
  /** See [meta.observed]. */
  observed: dict<watchers>,
  /** See [meta.proxied]. */
  proxied: dict<meta<'c>>,
  /** See [meta.computes]. */
  computes: dict<handle>,
}

type signal<'a> = {mutable value: 'a}
type readonly<'a> = {data: 'a}
type setter<'a> = 'a => unit
type canopy = {
  live: Set.t<string>,
  idle: Set.t<string>,
}
type deriver<'p> = {
  /** 
   * Return a derived value to be inserted into a tilia object. This is like
   * a computed but with the tilia object as parameter.
   * 
   * @param f The computation function that takes the tilia object as parameter.
   */
  derived: 'a. ('p => 'a) => 'a,
}
type tilia = {
  tilia: 'a. 'a => 'a,
  carve: 'a. (deriver<'a> => 'a) => 'a,
  observe: (unit => unit) => unit => unit,
  watch: 'a. (unit => 'a, 'a => unit) => unit => unit,
  batch: (unit => unit) => unit,
  signal: 'a. 'a => (signal<'a>, setter<'a>),
  derived: 'a. (unit => 'a) => signal<'a>,
  source: 'a 'ignored. ('a, ('a, 'a => unit) => 'ignored) => 'a,
  store: 'a. (('a => unit) => 'a) => 'a,
  /** internal */
  _observe: (unit => unit) => observer,
}

let _meta: 'a => nullable<meta<'a>> = p => Reflect.get(p, metaKey)

@inline
let _observe = (root, notify) => {
  let observer = {root, notify, observing: [], queue: root.expired, waiting: false}
  root.observer = Value(observer)
  observer
}

let observeKey = (observed, key, computes) => {
  switch Dict.get(observed, key) {
  | Value(w) => w
  | _ => {
      let w = {
        state: Pristine,
        key,
        observed,
        observers: Set.make(),
        computes,
      }
      Dict.set(observed, key, w)
      w
    }
  }
}

// A throw ends its observer only.
let run = observer =>
  if observer.waiting {
    observer.waiting = false
    try observer.notify() catch {
    | _e => setError(observer.root, %raw(`_e`))
    }
  }

let maxRounds = 10_000

// A round runs the observers that wait, and the next one those they woke.
let drain = (root, queue, run) => {
  let rounds = ref(0)
  while Queue.filled(queue) {
    let round = Queue.take(queue)
    rounds := rounds.contents + 1
    if rounds.contents > maxRounds {
      setError(root, %raw(`new Error("tilia: observers wake each other without end")`))
    } else {
      Array.forEach(round, run)
    }
  }
}

// An observer must not see a computed value that waits for its rebuild.
let refresh = root => drain(root, root.stale, run)

// The lock keeps one queue: an observer that expires during the flush waits for
// the next round. _canopy also flushes inside a batch or a flush.
let flush = root => {
  let lock = root.lock
  root.lock = true
  refresh(root)
  drain(root, root.expired, observer => {
    run(observer)
    refresh(root)
  })
  root.lock = lock

  let gc = root.gc
  if Set.size(gc.active) >= gc.threshold {
    Set.forEach(gc.quarantine, w => {
      if w.state === Pristine && Set.size(w.observers) === 0 {
        w.state = Cleared
        Dict.delete(w.observed, w.key)
      }
    })

    gc.quarantine = gc.active
    gc.active = Set.make()
  }
  if !lock && root.error !== Undefined {
    let e = root.error
    root.error = Undefined
    reraise(e)
  }
}

// Runs fn, then flushes once. A throw of fn passes through the flush.
let batch = (root, fn) =>
  if root.lock {
    fn()
  } else {
    root.lock = true
    try fn() catch {
    | _e => root.error = %raw(`_e`)
    }
    root.lock = false
    flush(root)
  }

let unwatch = (observer: observer, prune: bool) => {
  let root = observer.root
  Array.forEach(observer.observing, watchers => {
    if (
      watchers.state == Pristine &&
      // No need to delete if state isn't Pristine
      Set.delete(watchers.observers, observer) &&
      Set.size(watchers.observers) === 0
    ) {
      // Add to gc set
      Set.add(root.gc.active, watchers)

      // Prune cold computed dependencies on disposal.
      if prune {
        switch Dict.get(watchers.computes, watchers.key) {
        | Value(c) => c.clear(true)
        | _ => ()
        }
      }
    }
  })
  switch root.observer {
  | Value(o) if o === observer => {
      root.observer = Undefined
      if !root.lock {
        flush(root)
      }
    }
  | _ => ()
  }
}

let _clear = (observer: observer) => {
  observer.waiting = false
  unwatch(observer, true)
}

// A computed that throws here does not stop the subscription to the other keys.
let warm = (root, w: watchers) =>
  switch Dict.get(w.computes, w.key) {
  | Value(c) =>
    try c.warm() catch {
    | _e => setError(root, %raw(`_e`))
    }
  | _ => ()
  }

let _ready = (observer: observer, notifyIfChanged: bool) => {
  ignore(
    Array.findWithIndex(observer.observing, (w, idx) => {
      switch w.state {
      | Pristine => {
          ignore(Set.add(w.observers, observer))
          warm(observer.root, w)
          // The warm value changed: the observer is notified.
          w.state !== Pristine
        }
      | Changed | Cleared if notifyIfChanged => {
          unwatch(observer, false)
          observer.notify()
          true // abort find
        }
      | _ => {
          // Cleared or Changed, but without notifyIfChanged.
          // We need to re-subscribe to the key. A computed is built first: its
          // new value is not a change for this observer.
          warm(observer.root, w)
          let w = observeKey(w.observed, w.key, w.computes)
          ignore(Set.add(w.observers, observer))
          observer.observing[idx] = w
          false
        }
      }
    }),
  )
  let root = observer.root
  switch root.observer {
  | Value(o) if o === observer => {
      root.observer = Undefined
      if !root.lock {
        flush(root)
      }
    }
  // The error of a computed value is for the render that reads it, and not for
  // the next write.
  | _ if notifyIfChanged && !root.lock && root.error !== Undefined => flush(root)
  | _ => ()
  }
}

let ownKeys = (
  root: root,
  observed: dict<watchers>,
  computes: dict<handle>,
  target: 'a,
): 'b => {
  let keys = Reflect.ownKeys(target)
  switch root.observer {
  | Value(o) => {
      let w = observeKey(observed, indexKey, computes)
      Array.push(o.observing, w)
    }
  | _ => ()
  }
  keys
}

let notify = (root, observed, key) => {
  switch Dict.get(observed, key) {
  | Value(watchers) => {
      // No need to remember this observed key
      Dict.delete(observed, key)
      watchers.state = Changed

      // Notify
      Set.forEach(watchers.observers, observer => {
        unwatch(observer, false)
        observer.waiting = true
        Array.push(observer.queue, observer)
      })

      // Only the lock holds the flush. An observer only collects reads, so
      // a render that stops before its end cannot block notifications.
      if !root.lock {
        flush(root)
      }
    }
  | _ => ()
  }
}

@inline
let sourceCallback = (set, source: source<'a, 'b>) => {
  let v = source.value
  let val = ref(v)
  let set = v => {
    val := v
    set(v)
  }
  // Set initial value
  set(v)
  () => {
    // source.source can be a computed. We resolve inside the callback.
    let callback = source.source
    callback(val.contents, set)
    val.contents
  }
}

@inline
let storeCallback = (set, store: store<'a>) => {
  // store.store can be a computed. We resolve inside the callback.
  () => store.store(set)
}

@inline
let getValue = (compile, set, value) => {
  let rec get = value => {
    switch Typeof.dynamic(value) {
    | Undefined | Null => value
    | Value(dynamic) => {
        let v = switch dynamic {
        | Compiled({rebuild}) => rebuild()
        | Computed(callback) => compile(callback)
        | Source(source) => compile(sourceCallback(set, source))
        | Store(store) => compile(storeCallback(set, store))
        }
        Typeof.proxiable(v) ? get(v) : v
      }
    }
  }
  get(value)
}

type observerRef = {mutable o: nullable<observer>}
type lastValue<'a> = {mutable v: 'a}

// One flush: a reader of the key and of the list of keys runs once.
let notifyBoth = ({root, observed}: node<'c>, key: string) => {
  let lock = root.lock
  root.lock = true
  notify(root, observed, key)
  notify(root, observed, indexKey)
  root.lock = lock
  if !lock {
    flush(root)
  }
}

let uncompute = (node: node<'c>, key: string) =>
  switch Dict.get(node.computes, key) {
  | Value(c) => {
      Dict.delete(node.computes, key)
      c.clear(false)
    }
  | _ => ()
  }

let deleteProperty = (node: node<'c>, isArray: bool, target: 'a, key: string) => {
  let hadKey = Object.hasOwn(target, key)
  let res = Reflect.deleteProperty(target, key)
  Dict.delete(node.proxied, key)
  uncompute(node, key)
  if hadKey {
    // The length of an array does not change.
    isArray ? notify(node.root, node.observed, key) : notifyBoth(node, key)
  }
  res
}

let rec set = (
  node: node<'c>,
  isArray: bool,
  fromComputed: bool,
  target: 'a,
  key: string,
  value: 'b,
) => {
  let hadKey = Object.hasOwn(target, key)
  let prev = Reflect.get(target, key)
  let proxiable = Typeof.proxiable(value)
  let same = if prev === value {
    hadKey
  } else if proxiable {
    switch _meta(value) {
    | Value(m) => m.target === prev
    | _ => false
    }
  } else {
    false
  }
  if same {
    true
  } else {
    switch Reflect.set(target, key, value) {
    | false => false
    | true =>
      let key = if isArray && key === "length" {
        indexKey
      } else {
        key
      }

      if proxiable {
        Dict.delete(node.proxied, key)
      }
      if !fromComputed {
        // Not a computed rebuild: clear any existing compute on this key
        uncompute(node, key)
      }
      switch Typeof.dynamic(value) {
      | Undefined | Null => {
          if hadKey {
            notify(node.root, node.observed, key)
          } else if prev === value {
            // new key without a value: its readers see no change
            notify(node.root, node.observed, indexKey)
          } else {
            // new key: trigger index
            notifyBoth(node, key)
          }
          true
        }
      | Value(_) =>
        // Dynamic value
        batch(node.root, () => {
          if !hadKey {
            notify(node.root, node.observed, indexKey)
          }
          switch Dict.get(node.observed, key) {
          | Value(w) if w.state === Pristine && Set.size(w.observers) > 0 => {
              // Computed value is observed: rebuild and notify if changed
              // Put back previous value to detect changes
              ignore(Reflect.set(target, key, prev))
              let compile = callback => compile(node, isArray, target, key, callback)
              let setter = v => ignore(set(node, isArray, true, target, key, v))
              let v = getValue(compile, setter, value)
              ignore(set(node, isArray, true, target, key, v))
            }
          // A render that read this key is not ready yet: it must run again.
          | _ => notify(node.root, node.observed, key)
          }
        })
        true
      }
    }
  }
}

and compile = (node: node<'c>, isArray: bool, target: 'a, key: string, callback: unit => 'b) => {
  let lastValue: lastValue<'b> = {v: %raw(`undefined`)}
  let observer = {o: Undefined}
  // Initial compute has raw callback as rebuild method
  let compute: compute<'b> = {
    rebuild: %raw(`undefined`),
  }

  let compiled = Compiled(compute)
  ignore(Reflect.set(compiled, dynamicKey, true))

  let rec notify = () => {
    let v = Reflect.get(target, key)
    if v !== compiled {
      lastValue.v = v
    }

    switch Dict.get(node.observed, key) {
    | Value(w) if Set.size(w.observers) > 0 =>
      // We have active observers on this key.
      // Rebuild and if the key changed, it will notify.
      ignore(set(node, isArray, true, target, key, rebuild()))
    | Value(w) => {
        // No active listeners.
        w.state = Changed
        Dict.delete(node.observed, key)
        ignore(Dict.delete(node.proxied, key))
        ignore(Reflect.set(target, key, compiled))
      }
    | _ => {
        // We do not have any observers: reset value.
        // Make sure the previous proxy (if any) is removed so that it is not
        // served in place of triggering the compute.
        ignore(Dict.delete(node.proxied, key))
        ignore(Reflect.set(target, key, compiled))
      }
    }
  }
  and rebuild = () => {
    // Make sure any further read gets the last value until we are done with
    // rebuilding the value. This is also useful if the callback needs the
    // previous value and to detect unchanged value.  If possible, the callback
    // should avoid accessing this value because it can be undefined on first
    // run and breaks typing.
    let curr = Reflect.get(target, key)
    if curr === compiled {
      ignore(Reflect.set(target, key, lastValue.v))
    } else {
      lastValue.v = curr
    }
    let o: observer = {root: node.root, notify, observing: [], queue: node.root.stale, waiting: false}
    observer.o = Value(o)

    let {observer: previous, lock} = node.root
    node.root.observer = Value(o)
    // Writes in the callback wait for a flush.
    node.root.lock = true
    let v = try callback() catch {
    | _e => {
        node.root.lock = lock
        _clear(o)
        node.root.observer = previous
        // A blown computed must never run again: replace its rebuild with a
        // stub rethrowing the original error and keep the compiled marker in
        // the slot so every read surfaces the error (writing the key clears
        // the failure along with the compute).
        compute.rebuild = () => rethrow(%raw(`_e`))
        ignore(Reflect.set(target, key, compiled))
        rethrow(%raw(`_e`))
      }
    }

    node.root.lock = lock
    // We need to reset previous observer before calling setReady so that
    // setReady does not trigger flush.
    node.root.observer = previous

    // Computed should not rebuild on change.

    if Array.length(o.observing) === 0 {
      // FIXME: How to clear if the rebuild is observing itself ?
      _clear(o)
      Dict.delete(node.computes, key)
    } else {
      _ready(o, false)
    }
    v
  }
  compute.rebuild = rebuild

  // Proxy of the pruned value, put back by warm with the value.
  let pruned = ref(Nullable.undefined)
  let clear = reset => {
    switch observer.o {
    | Value(o) => {
        _clear(o)
        if reset {
          // Keep lastValue and the dependencies, but force the next read to
          // rebuild.
          let v = Reflect.get(target, key)
          if v !== compiled {
            lastValue.v = v
          }
          pruned := Dict.get(node.proxied, key)
          ignore(Dict.delete(node.proxied, key))
          ignore(Reflect.set(target, key, compiled))
        } else {
          ignore(%raw(`o.observing.length = 0`))
        }
      }
    | _ => ()
    }
  }
  let warm = () =>
    // A blown compute keeps its error for the next read.
    if Reflect.get(target, key) === compiled && compute.rebuild === rebuild {
      let proxied = pruned.contents
      pruned := Nullable.undefined
      switch observer.o {
      // No dependency changed since the prune: the last value is still valid.
      | Value(o)
        if Array.length(o.observing) > 0 &&
          Array.every(o.observing, w => w.state === Pristine) => {
          ignore(Reflect.set(target, key, lastValue.v))
          switch proxied {
          | Value(m) if m.target === lastValue.v => Dict.set(node.proxied, key, m)
          | _ => ()
          }
          _ready(o, false)
        }
      | _ => ignore(set(node, isArray, true, target, key, rebuild()))
      }
    }
  Dict.set(node.computes, key, {clear, warm})
  rebuild()
}

// A shorter length removes entries: their readers hear it. An array method
// deletes the entries itself before it sets the length.
let setEntry = (node: node<'c>, target: array<'a>, key: string, value: 'b) => {
  let last = Array.length(target) - 1
  if key === "length" && Typeof.int(value) <= last && Object.hasOwn(target, Int.toString(last)) {
    batch(node.root, () => {
      ignore(set(node, true, false, target, key, value))
      for i in Array.length(target) to last {
        let key = Int.toString(i)
        Dict.delete(node.proxied, key)
        uncompute(node, key)
        notify(node.root, node.observed, key)
      }
    })
    true
  } else {
    set(node, true, false, target, key, value)
  }
}

let rec get = (node: node<'c>, meta: meta<'a>, isArray: bool, target: 'a, key: string): 'b => {
  if key === metaKey {
    // We use this to avoid argument removal by compilation (it is not included
    // in JS compiled code).
    ignore(meta)
    // We use raw to avoid type
    %raw(`meta`)
  } else if key === dynamicKey {
    %raw(`undefined`)
  } else {
    // A read in a batch sees the writes before it.
    if Queue.filled(node.root.stale) {
      refresh(node.root)
    }
    let value = Reflect.get(target, key)
    let own = Object.hasOwn(target, key)
    if value === undefined || own {
      switch node.root.observer {
      | Value(o) =>
        if isArray && key == "length" {
          let w = observeKey(node.observed, indexKey, node.computes)
          Array.push(o.observing, w)
        } else {
          let w = observeKey(node.observed, key, node.computes)
          Array.push(o.observing, w)
        }
      | _ => ()
      }

      if Typeof.proxiable(value) && !Object.readonly(target, key) {
        switch Dict.get(node.proxied, key) {
        | Value(m) => m.proxy
        | _ => {
            let compile = callback => compile(node, isArray, target, key, callback)
            let setter = v => ignore(set(node, isArray, true, target, key, v))
            let v = getValue(compile, setter, value)
            if v !== value {
              ignore(Reflect.set(target, key, v))
            }
            if Typeof.proxiable(v) {
              let m = proxify(node.root, v)
              Dict.set(node.proxied, key, m)
              m.proxy
            } else {
              v
            }
          }
        }
      } else {
        // Not proxiable or readonly
        value
      }
    } else {
      // Prototype value
      value
    }
  }
}

and proxify = (root: root, target: 'a): meta<'a> => {
  switch _meta(target) {
  | Value(m) if m.root === root => m
  | Value(m) => proxify(root, m.target)
  | _ =>
    let node: node<'b> = {
      root,
      observed: Dict.make(),
      proxied: Dict.make(),
      computes: Dict.make(),
    }
    let meta: meta<'a> = %raw(`(node.target = target, node)`)
    let isArray = Typeof.array(target)
    let proxy = Proxy.make(
      target,
      {
        "set": isArray ? setEntry(node, ...) : set(node, false, false, ...),
        "deleteProperty": deleteProperty(node, isArray, ...),
        "get": get(node, meta, isArray, ...),
        "ownKeys": ownKeys(node.root, node.observed, node.computes, ...),
      },
    )
    meta.proxy = proxy
    meta
  }
}

let _done = (o: observer) => o.root.observer = Undefined

let makeTilia = (root: root) =>
  (value: 'a) => {
    if !Typeof.proxiable(value) {
      raise("tilia: value is not an object or array")
    }
    proxify(root, value).proxy
  }

let makeDerived = p =>
  fn => {
    let v = Computed(() => fn(p.contents))
    ignore(Reflect.set(v, dynamicKey, true))
    %raw(`v`)
  }

external makeReactive: (
  // derived
  ('p => 'a) => 'a
) => deriver<'p> = "makeReactive"

%%raw(`
function makeReactive(derived) {
  return { derived }
}
`)

let makeCarve = (root: root) =>
  (fn: deriver<'a> => 'a) => {
    let p = ref(%raw(`{}`))
    let ctx = makeReactive(makeDerived(p))
    let value = fn(ctx)
    if !Typeof.proxiable(value) {
      raise("tilia: value is not an object or array")
    }
    let value = proxify(root, value).proxy
    p := value
    value
  }

let makeObserve = (root: root) =>
  (callback: unit => unit) => {
    let live = ref(true)
    let clear = ref(() => ())
    let rec notify = () => {
      // A flush can run this inside a render: the render keeps its observer.
      let previous = root.observer
      let o = _observe(root, notify)
      clear := (() => _clear(o))
      try {
        callback()
        // The callback can stop its own observation.
        if live.contents {
          _ready(o, true)
        }
      } catch {
      | _e => {
          setError(root, %raw(`_e`))
          _clear(o)
        }
      }
      root.observer = previous
    }
    // The error of another observer is thrown at the end of the batch, and not
    // inside this observer.
    batch(root, notify)
    () => {
      live := false
      clear.contents()
    }
  }

let makeWatch = (root, observe_) =>
  (callback: unit => 'a, effect: 'a => unit) => {
    let live = ref(true)
    let clear = ref(() => ())
    // Like observe, a throw logs the error, stops the watch and resets
    // root.observer. The flush re-throws the error.
    let guard = (o, run) =>
      try run() catch {
      | _e => {
          setError(root, %raw(`_e`))
          _clear(o)
        }
      }
    let rec notify = () => {
      // A flush can run this inside a render: the render keeps its observer.
      let previous = root.observer
      let o = observe_(notify)
      clear := (() => _clear(o))
      guard(o, () => {
        let v = callback()
        _done(o)
        // The capture or the effect can stop the watch.
        if live.contents {
          effect(v)
        }
        if live.contents {
          // The watch does not hear its own writes through a computed value.
          refresh(root)
          _ready(o, false)
        }
      })
      root.observer = previous
    }
    // First registration: effect not called
    batch(root, () => {
      let previous = root.observer
      let o = observe_(notify)
      clear := (() => _clear(o))
      guard(o, () => {
        ignore(callback())
        _ready(o, false)
      })
      root.observer = previous
    })
    () => {
      live := false
      clear.contents()
    }
  }

let makeBatch = (root: root) => (callback: unit => unit) => batch(root, callback)

let orphanError = "Cannot modify or access the value of an orphan computation. See https://tiliajs.dev/errors#orphan"

let warningHandler = () =>
  {
    "set": (_, _key, _value) => {
      raise(orphanError)
    },
    "deleteProperty": (_, _key) => {
      raise(orphanError)
    },
    "get": (target, key) => {
      // Allow access ONLY to internal properties that Tilia needs to identify dynamic values
      if key === dynamicKey || key === metaKey || key === "TAG" || key === "_0" {
        Reflect.get(target, key)
      } else {
        // Throw error for any other property access, including valueOf, toString, toJSON
        // These are exactly what we want to catch (e.g., trouble * 2 calls valueOf)
        raise(orphanError)
      }
    },
    "ownKeys": target => Reflect.ownKeys(target),
  }

let computed = fn => {
  let v = Computed(fn)
  ignore(Reflect.set(v, dynamicKey, true))
  Proxy.make(v, warningHandler())
}

let makeSource = tilia =>
  (value, source) => {
    ignore(tilia)
    let s = switch Typeof.dynamic(source) {
    | Value(d) => {
        // We wrap source in tilia so that computed in the source can be resolved.
        // Example: source("foo", derived(getFoo))
        ignore(d)
        %raw(`tilia({value, source: d})`)
      }
    // We do not wrap non-dynamic sources to avoid unnecessary wrapping and allow computed removal for
    // non-dynamic values.
    | _ => {value, source}
    }
    let v = Source(s)
    ignore(Reflect.set(v, dynamicKey, true))
    %raw(`v`)
  }

let makeStore = tilia =>
  callback => {
    ignore(tilia)
    let s = switch Typeof.dynamic(callback) {
    | Value(d) => {
        // We wrap store in tilia so that computed in the store can be resolved.
        // Example: store(derived(getFoo))
        ignore(d)
        %raw(`tilia({store: d})`)
      }
    // We do not wrap non-dynamic sources to avoid unnecessary wrapping and allow computed removal for
    // non-dynamic values.
    | _ => {store: callback}
    }
    let v = Store(s)
    ignore(Reflect.set(v, dynamicKey, true))
    %raw(`v`)
  }

@inline
let makeSignal = (tilia: signal<'a> => signal<'a>) =>
  (value: 'c) => {
    let s = tilia({value: value})
    let set = v => s.value = v
    (s, set)
  }
let makeDerived = (tilia: signal<'a> => signal<'a>) =>
  (fn: 'c) => tilia({value: computed(() => fn())})

let _done = (o: observer) => o.root.observer = Undefined

/* We use this external hack to have polymorphic functions (without this, they
 * become monomorphic).
 */
external connector: (
  // tilia
  'a => 'a,
  // carve
  (deriver<'c> => 'c) => 'c,
  // observe
  (unit => unit) => unit => unit,
  // watch
  (unit => 'w, 'w => unit) => unit => unit,
  // batch
  (unit => unit) => unit,
  // extra
  // signal
  's => (signal<'s>, setter<'s>),
  // derived
  (unit => 't) => signal<'t>,
  // source
  ('t, ('t, 't => 'u) => 'v) => 't,
  // store
  ('w => unit) => 'w,
  // internal
  // _observe
  (unit => unit) => observer,
) => tilia = "connector"

%%raw(`
function connector(tilia, carve, observe, watch, batch, signal, derived, source, store, _observe) {
  return {
    tilia,
    carve,
    observe,
    watch,
    batch,
    // extra
    signal,
    derived,
    source,
    store,
    // internal
    _observe,
  };
}
`)

let make = (~gc=defaultGc): tilia => {
  let gc = {
    active: Set.make(),
    quarantine: Set.make(),
    threshold: gc,
  }
  let root = {
    observer: Undefined,
    expired: [],
    stale: [],
    lock: false,
    gc,
    error: Undefined,
    id: Math.random(),
  }
  // We need to use raw to hide the types here.
  let tilia = makeTilia(root)
  let _observe = _observe(root, ...)

  connector(
    tilia,
    makeCarve(root),
    makeObserve(root),
    makeWatch(root, _observe),
    makeBatch(root),
    // extra
    makeSignal(tilia),
    makeDerived(tilia),
    makeSource(tilia),
    makeStore(tilia),
    // Internal
    _observe,
  )
}

// Default context
let _ctx = switch Reflect.maybeGet(globalThis, ctxKey) {
| Value(ctx) => ctx
| _ => {
    let ctx = make()
    ignore(Reflect.set(globalThis, ctxKey, ctx))
    ctx
  }
}

let readonly = (data: 'a) => {
  let obj: readonly<'a> = %raw(`{}`)
  Object.defineProperty(
    obj,
    "data",
    {value: data, enumerable: true, writable: false, configurable: false},
  )
  obj
}

let lift = s => computed(() => s.value)

let _canopy = proxy => {
  let meta = switch _meta(proxy) {
  | Value(m) => m
  | _ => raise("_canopy: argument is not a tilia proxy")
  }
  flush(meta.root)
  let live = Set.make()
  let idle = Set.make()
  Object.keys(meta.target)->Array.forEach(key => {
    switch Dict.get(meta.observed, key) {
    | Value(w) if w.state === Pristine && Set.size(w.observers) > 0 => Set.add(live, key)
    | _ => Set.add(idle, key)
    }
  })
  {live, idle}
}

let tilia = _ctx.tilia
let carve = _ctx.carve
let observe = _ctx.observe
let watch = _ctx.watch
let batch = _ctx.batch
// extra
let signal = _ctx.signal
let derived = _ctx.derived
let source = _ctx.source
let store = _ctx.store
// internal
let _observe = _ctx._observe
// Opaque type for library developers
let _meta: 'a => nullable<'b> = p => Reflect.get(p, metaKey)
