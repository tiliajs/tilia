open EpureVitest
open Tilia

let observe = fn => observe(fn)->ignore
let watch = (fn, effect) => watch(fn, effect)->ignore

%%raw(`function throwString(e) { throw new Error(e) }`)

// The compiler removes a read that is not used.
%%raw(`function read() {}`)
external read: 'a => unit = "read"

external throw: 'a => 'b = "throwString"

module TestObject = {
  type t
  let make: unit => t = %raw(`() => ({})`)
  external get: (t, string) => string = "Reflect.get"
  external set: (t, string, string) => unit = "Reflect.set"
  external remove: (t, string) => unit = "Reflect.deleteProperty"
  external keys: t => array<string> = "Object.keys"
}

module AnyObject = {
  type descriptor<'a> = {writable: bool, value: 'a}
  external get: ('a, string) => 'b = "Reflect.get"
  external set: ('a, string, 'b) => bool = "Reflect.set"
  external deleteProperty: ('a, string) => unit = "Reflect.deleteProperty"
  external getOwnPropertyDescriptor: ('a, string) => nullable<descriptor<'b>> =
    "Object.getOwnPropertyDescriptor"
  external defineProperty: ('a, string, descriptor<'b>) => unit = "Object.defineProperty"

  let setReadonly: ('a, string, 'b) => unit = (o, k, v) => {
    defineProperty(o, k, {writable: false, value: v})
  }
  let readonly: ('a, string) => bool = (o, k) => {
    switch getOwnPropertyDescriptor(o, k) {
    | Value(d) => d.writable === false
    | _ => false
    }
  }
}

type dyn_name = {dname: string}
type user = {mutable name: string, mutable username: string}
type address = {mutable city: string, mutable zip: int}
type person = {
  mutable name: string,
  mutable address: address,
  mutable phone: nullable<string>,
  mutable other_address: address,
  mutable passions: array<string>,
  mutable notes: TestObject.t,
}
type domino = {label: string}
type listing = {items: array<string>}
type heading = {first: array<string>}
type tester = {mutable called: bool}
type error = {mutable message: option<string>}

let apply = fn => fn()

let person = () => {
  name: "John",
  address: {
    city: "Truth",
    zip: 1234,
  },
  phone: Undefined,
  other_address: {
    city: "Beauty",
    zip: 5678,
  },
  passions: ["fruits"],
  notes: TestObject.make(),
}

type item = {
  mutable name: string,
  mutable quantity: int,
}

type items = {
  all: array<item>,
  mutable sorted: array<item>,
  mutable selected: option<item>,
}

type simple_person = {
  mutable sname: string,
  mutable susername: string,
  address: address,
}

type watchers = {
  // Tracked key in parent
  key: string,
  // Set of observers to notify on change.
  observers: Set.t<Tilia.observer>,
}

type root = {
  observer: nullable<Tilia.observer>,
  lock: bool,
}

type rec meta<'a> = {
  target: 'a,
  observed: Map.t<string, watchers>,
  proxied: 'b. Map.t<string, meta<'b>>,
  computes: 'b. Map.t<string, bool => unit>,
  proxy: 'a,
  root: root,
}

// We need this because 'Tilia.meta' is an opaque type, not exposed.
let getMeta: 'a => nullable<meta<'a>> = obj => {
  let meta = Tilia._meta(obj)
  meta
}

type people = dict<person>

type track = {mutable flush: unit => unit}
let flush = (t: track, fn) => t.flush = fn

type familiy = dict<person>

type repo = {mutable data: dict<item>}
type dateo = {date: Date.t}

type machine = Blank | Loading | Loaded

type auth = NotAuthenticated | Authenticating | Authenticated

type enter<'a> = {mutable enter: 'a => unit}

type loading = {loaded: user => unit}

type ready = {
  user: user,
  logout: unit => unit,
}
type loggedOut = {loading: unit => unit}

type state =
  | SLoading(loading)
  | SReady(ready)
  | SLoggedOut(loggedOut)
  | SBlank

type storage = {app: state}

type app = {mutable form: readonly<person>}

type obj_with_int = {
  nb1: int,
  nb2: int,
}

type blown = {boom: string, twice: string}
type counter = {mutable count: int}

describe("Tilia", () => {
  it("Should observe leaf changes", () => {
    let m = {called: false}
    let p = tilia({name: "John", username: "jo"})
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John") // observe 'name'
    expect(m.called).toBe(false)
    _ready(o, true)

    // Update name with same value after ready
    p.name = "John"
    // Callback should not be called
    expect(m.called).toBe(false)

    // Update name with another value after ready
    p.name = "Mary"
    // Callback should be called
    expect(m.called).toBe(true)
    m.called = false

    // Update again
    p.name = "Three"
    // Callback should not be called
    expect(m.called).toBe(false)
  })

  it("Should observe", () => {
    open String
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    let clear = Tilia.observe(
      () => {
        p.username = p.name->toLowerCase->slice(~start=0, ~end=2)
      },
    )

    expect(p.username).toBe("jo")

    // Update with same name
    p.name = "John"
    // Observing callback not called
    expect(p.username).toBe("jo")

    // Update with another name
    p.name = "Mary"
    // Observing callback called
    expect(p.username).toBe("ma")

    clear()
    p.name = "John"
    // Observing callback not called
    expect(p.username).toBe("ma")
  })

  it("Should allow mutating in observed", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    observe(
      () => {
        if !(p.name->String.endsWith("OK")) {
          p.name = p.name ++ " OK"
        }
      },
    )

    expect(p.name).toBe("John OK")

    // Update with same name
    p.name = "John OK"
    // Observing callback not called
    expect(p.name).toBe("John OK")

    // Update with another name
    p.name = "Mary"
    // Observing callback called
    expect(p.name).toBe("Mary OK")
  })

  it("Should observe mutated keys", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    observe(
      () => {
        if p.username === "john" {
          p.username = "not john"
        }
      },
    )
    p.username = "john"
    expect(p.username).toBe("not john")

    p.username = "mary"
    expect(p.username).toBe("mary")

    p.username = "john"
    expect(p.username).toBe("not john")
  })

  it("Should proxy sub-objects", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(p.address.city).toBe("Truth") // observe 'address.city'
    expect(m.called).toBe(false)
    _ready(o, true)

    // Update name with same value after ready
    p.address.city = "Truth"
    // Callback should not be called
    expect(m.called).toBe(false)

    // Update name with another value after ready
    p.address.city = "Kindness"
    // Callback should be called
    expect(m.called).toBe(true)
    m.called = false

    // Update again
    p.address.city = "Sorrow"
    // Callback should not be called
    expect(m.called).toBe(false)
  })

  it("Should proxy array", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(p.passions[0]).toBe(Some("fruits")) // observe key 0
    _ready(o, true)

    // Update entry
    p.passions[0] = "watercolor"
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should watch array index", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(Array.length(p.passions)).toBe(1) // observe length
    _ready(o, true)

    // Insert new entry
    Array.push(p.passions, "watercolor")
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should watch object keys", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(Array.length(TestObject.keys(p.notes))).toBe(0) // observe keys
    _ready(o, true)

    // Insert new entry
    TestObject.set(p.notes, "2024-12-07", "Rebuilding Tilia in ReScript")
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should not watch each object key", () => {
    let m = {called: false}
    let p = person()
    TestObject.set(p.notes, "day", "Seems ok")
    TestObject.set(p.notes, "night", "Seems good")
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(Array.length(TestObject.keys(p.notes))).toBe(2) // observe keys
    _ready(o, true)

    // Insert new entry
    TestObject.set(p.notes, "night", "Full of stars")
    // Callback should not be called
    expect(m.called).toBe(false)
  })

  it("Should not clone added objects", () => {
    let p = person()
    let a = {
      city: "Storm",
      zip: 9999,
    }
    let p = tilia(p)
    p.address = a

    expect(p.address.city).toBe("Storm")

    // Changing sub-object
    p.address.city = "Rain"

    // Changes original
    expect(a.city).toBe("Rain")
  })

  it("Should share tracking in same tree", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(p.address.city).toBe("Truth") // observe 'city'
    _ready(o, true)
    expect(m.called).toBe(false)
    p.other_address = p.address
    p.other_address.city = "Love"
    // Should share the same proxy branch
    expect(p.address === p.other_address).toBe(true)

    expect(m.called).toBe(true)
  })

  it("Should not share tracking in another forest", () => {
    let m = {called: false}
    let ctx1 = make()
    let ctx2 = make()
    let p1 = ctx1.tilia(person())
    let p2 = ctx2.tilia(person())
    ctx1.observe(
      () => {
        // observe 'city'
        expect(p1.address.city).toBe(p1.address.city)
        m.called = true
      },
    )->ignore
    m.called = false
    expect(m.called).toBe(false)

    // Shares the same target, but not the same proxy
    p2.other_address = p1.address
    p2.other_address.city = "Love"
    // Should not call observer on p1
    expect(m.called).toBe(false)
    // The value changed without proxy call (target is the same).
    expect(p1.address.city).toBe("Love")
    p1.address.city = "Life"
    expect(m.called).toBe(true)
  })

  it("Should notify on key deletion", () => {
    let m = {called: false}
    let p = tilia(person())
    TestObject.set(p.notes, "hello", "Everyone")
    let o = _observe(() => m.called = true)
    expect(TestObject.get(p.notes, "hello")).toBe("Everyone") // observe "hello" key
    _ready(o, true)

    // Remove entry
    TestObject.remove(p.notes, "hello")
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should not proxy or watch prototype methods", () => {
    let m = {called: false}
    let p = tilia(person())
    let o = _observe(() => m.called = true)
    let x = TestObject.get(p.notes, "constructor")
    expect(x === TestObject.get(%raw(`{}`), "constructor")).toBe(true)
    _ready(o, true)

    // Edit
    TestObject.set(p.notes, "constructor", "haha")
    // Callback should be called
    expect(m.called).toBe(false)
  })

  it("Should not proxy readonly properties", () => {
    let m = {called: false}
    let p1 = person()
    let tree = %raw(`{}`)
    AnyObject.setReadonly(tree, "person", p1)
    expect(AnyObject.readonly(tree, "person")).toBe(true)
    let tree = tilia(tree)
    let o = Tilia._observe(() => m.called = true)
    let p2 = AnyObject.get(tree, "person")
    expect(p2 === p1).toBe(true)
    _ready(o, true)

    // Cannot set
    expect(AnyObject.set(tree, "person", person())).toBe(false)

    // Callback should not be called
    expect(m.called).toBe(false)

    // Exact original value is always returned
    expect(AnyObject.get(tree, "person") === p1).toBe(true)
  })

  it("Should observe undefined values", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    let phone = p.phone
    expect(phone === Undefined).toBe(true)
    _ready(o, true)

    p.phone = Value("123 456 789")
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should observe null values", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    let phone = p.phone
    expect(phone === Undefined).toBe(true)
    _ready(o, true)

    p.phone = Null
    expect(m.called).toBe(true)
    m.called = false

    let o2 = _observe(() => m.called = true)
    let phone2 = p.phone
    expect(phone2 === Null).toBe(true)
    _ready(o2, true)

    p.phone = Value("555")
    expect(m.called).toBe(true)
  })

  it("Should notify if update before ready", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = Tilia._observe(() => m.called = true)
    expect(p.name).toBe("John") // observe 'name'
    expect(m.called).toBe(false)

    // Update name before ready
    p.name = "One"
    // Callback should not be called
    expect(m.called).toBe(false)
    _ready(o, true)
    // Callback should be called during ready
    expect(m.called).toBe(true)
  })

  it("Should notify on many updates before ready", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John") // observe 'name'
    expect(m.called).toBe(false)

    _ready(o, true)
    p.name = "One"
    p.name = "Two"
    p.name = "Three"
    // Callback should be called during ready
    expect(m.called).toBe(true)
  })

  it("Should clear common key on clear", () => {
    let m1 = {called: false}
    let m2 = {called: false}
    let p = person()
    let p = tilia(p)
    let o1 = _observe(() => m1.called = true)
    expect(p.name).toBe("John") // o1 observe 'name'
    let o2 = _observe(() => m2.called = true)
    expect(p.name).toBe("John") // o2 observe 'name'
    _ready(o1, true) // o1 register, o2 not registered
    _clear(o1) // removes watchers (set empty)
    _ready(o2, true)
    expect(m2.called).toBe(false)

    // Update 'name'
    p.name = "Mary"
    // Callback should be called
    expect(m2.called).toBe(true)
  })

  // React strict mode
  it("Should support ready, clear, ready", () => {
    let m = {called: false}
    let p = person()
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John") // o observe 'name'
    _ready(o, true)
    _clear(o)
    _ready(o, true)
    expect(m.called).toBe(false)

    // Update 'name'
    p.name = "Mary"
    // Callback should be called
    expect(m.called).toBe(true)
  })

  it("Should support sub-object in array", () => {
    open Option
    let m = {called: false}
    let items = tilia({
      all: [
        {name: "banana", quantity: 4},
        {name: "carrot", quantity: 8},
        {name: "apple", quantity: 2},
      ],
      // apple
      // banana
      // carrot
      sorted: [],
      selected: None,
    })
    items.sorted = computed(
      () => {
        Array.toSorted(items.all, (a, b) => String.compare(a.name, b.name))
      },
    )
    let o = _observe(() => m.called = true)
    expect(getOrThrow(items.sorted[2]).name).toBe("carrot") // o observe [2] and [2].name
    _ready(o, true)
    items.selected = items.all[1] // carrot
    expect(m.called).toBe(false)
    getOrThrow(items.selected).name = "avocado"
    expect(m.called).toBe(true)
    expect(getOrThrow(items.sorted[2]).name).toBe("banana")
    // apple
    // avocado (ex carrot)
    // banana
  })

  it("Should get internals with _meta", () => {
    let person = {
      sname: "Mary",
      susername: "mama78",
      address: {city: "Los Angleless", zip: 1234},
    }
    let p = tilia(person)
    observe(
      () => {
        p.susername = p.sname
        p.susername = p.address.city
      },
    )
    let o = _observe(_ => ())
    expect("Los Angleless").toBe(p.address.city)
    _ready(o, true)

    switch getMeta(p) {
    | Value(meta) => {
        expect(person).toBe(meta.target)
        let n = Option.getOrThrow(Map.get(meta.observed, "sname"))
        expect(1).toBe(Set.size(n.observers))

        let address = Option.getOrThrow(Map.get(meta.proxied, "address")).proxy
        expect(p.address).toBe(address)

        let meta = getMeta(address)
        switch meta {
        | Value(meta) => {
            expect(person.address).toBe(meta.target)
            let n = Option.getOrThrow(Map.get(meta.observed, "city"))
            expect(2).toBe(Set.size(n.observers))
          }
        | _ => throw("Meta is undefined")
        }
      }
    | _ => throw("Meta is undefined")
    }
  })

  it("Should clear if ready never called", () => {
    let m = {called: false}
    let p = tilia(person())
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John") // o observe 'name'

    // Ready never called
    // Observers should be zero
    switch getMeta(p) {
    | Value(meta) => {
        let n = Option.getOrThrow(Map.get(meta.observed, "name"))
        expect(0).toBe(Set.size(n.observers))
      }
    | _ => throw("Meta is undefined")
    }
    _clear(o)
  })

  it("Should delete observations on set", () => {
    let p: people = Dict.make()
    Dict.set(p, "john", person())
    let m = {called: false}
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    let j = Dict.getUnsafe(p, "john")
    expect(j.name).toBe("John") // o observe 'john.name'
    _ready(o, true)

    switch getMeta(p) {
    | Value(meta) => {
        let n = Option.getOrThrow(Map.get(meta.observed, "john"))
        expect(1).toBe(Set.size(n.observers))
        Dict.set(p, "john", person())

        let n = Map.get(meta.observed, "john")
        expect(None).toBe(n)
      }
    | _ => throw("Meta is undefined")
    }
  })

  it("Should delete observations on delete", () => {
    let p: people = Dict.make()
    Dict.set(p, "john", person())
    let m = {called: false}
    let p = tilia(p)
    let o = _observe(() => m.called = true)
    let j = Dict.getUnsafe(p, "john")
    expect(j.name).toBe("John") // o observe 'john.name'
    _ready(o, true)

    switch getMeta(p) {
    | Value(meta) => {
        let n = Option.getOrThrow(Map.get(meta.observed, "john"))
        expect(1).toBe(Set.size(n.observers))
        Dict.delete(p, "john")

        let n = Map.get(meta.observed, "john")
        expect(None).toBe(n)
      }
    | _ => throw("Meta is undefined")
    }
  })

  it("Should create computed", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    let m = {called: false}
    p.name = computed(
      () => {
        m.called = true
        p.username ++ " OK"
      },
    )
    // Not called: does not have observers
    expect(m.called).toBe(false)

    p.username = "mary"
    expect(m.called).toBe(false)
    // On read, the callback is called
    expect(p.name).toBe("mary OK")
    expect(m.called).toBe(true)
  })

  it("Should set computed for recursive computed in object", () => {
    let m = {called: false}

    // To not reference self in the computed, we need first create
    // the object and then the computed.
    let p = tilia({name: "Milo", username: "milo"})
    p.name = computed(
      () => {
        m.called = true
        p.username ++ " is OK"
      },
    )

    // Not called: does not have observers
    expect(m.called).toBe(false)

    // On read, the callback is called
    expect(p.name).toBe("milo is OK")
    expect(m.called).toBe(true)
    m.called = false
    expect(p.name).toBe("milo is OK")
    expect(m.called).toBe(false)
  })

  it("Should proxify computed object", () => {
    let m = {called: false}
    let x = tilia(person())
    let p = tilia({
      name: "Louise",
      address: computed(
        () => {
          m.called = true
          {city: "Wild " ++ x.name, zip: 1234}
        },
      ),
      phone: Value("827013"),
      other_address: {city: "Angels", zip: 1234},
      passions: [],
      notes: TestObject.make(),
    })
    expect(m.called).toBe(false)
    let mo = {called: false}
    let o = _observe(() => mo.called = true)
    expect(p.address.city).toBe("Wild John")
    _ready(o, true)
    expect(m.called).toBe(true)
    m.called = false
    expect(mo.called).toBe(false)
    x.name = "Mary"
    expect(m.called).toBe(true)
    expect(mo.called).toBe(true)
  })

  it("Should not notify if unchanged computed", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    let mo = {called: false}
    observe(
      () => {
        expect(p.name).toBe(p.name) // Read p.name
        mo.called = true
      },
    )
    expect(mo.called).toBe(true)
    mo.called = false

    // Replacing a raw value with a computed with the same value should not
    // trigger a notification.
    let mc = {called: false}
    p.name = computed(
      () => {
        expect(p.username).toBe(p.username)
        mc.called = true
        p.name
      },
    )
    // Computed called (because it has observers)
    expect(mc.called).toBe(true)
    mc.called = false

    // Observer not called because value did not change
    expect(mo.called).toBe(false)

    // Compute called
    p.username = "mary"
    expect(mc.called).toBe(true)
    // Value did not change: not notified
    expect(mo.called).toBe(false)
  })

  it("Should clear compute on deleting key", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    let m = {called: false}
    p.name = computed(
      () => {
        m.called = true
        p.username ++ " OK"
      },
    )
    expect(m.called).toBe(false)
    AnyObject.deleteProperty(p, "name")

    p.username = "mary"
    expect(m.called).toBe(false)
    expect(p.name).toBe(%raw(`undefined`))
    expect(m.called).toBe(false)
  })

  it("Should clear compute on replacing compute", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    let m = {called: false}
    p.name = computed(
      () => {
        m.called = true
        p.username ++ " is nice"
      },
    )
    // Trigger first compute (and observations)
    expect(p.name).toBe("jo is nice")
    expect(m.called).toBe(true)
    m.called = false

    p.name = computed(() => p.username ++ " is beautiful")

    p.username = "Lisa"
    expect(p.name).toBe("Lisa is beautiful")
    expect(m.called).toBe(false)
  })

  it("Compute should notify cache observer on dependency change", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)

    // ================= mo observes p.name
    let mo = {called: false}
    observe(
      () => {
        expect(p.name).toBe(p.name)
        mo.called = true
      },
    )
    mo.called = false

    // ================= mc1 observes p.username ==> John
    let mc1 = {called: false}
    p.name = computed(
      () => {
        expect(p.username).toBe(p.username) // Just to read value from proxy
        mc1.called = true
        "John"
      },
    )
    mc1.called = false

    // On compute setup, observer is not notified (because the initial value did not change).
    // change).
    expect(mo.called).toBe(false)

    // ================= mc2 observes p.username ==> Ariana
    let mc2 = {called: false}
    p.name = computed(
      () => {
        expect(p.username).toBe(p.username) // Just to read value from proxy
        mc2.called = true
        "Ariana"
      },
    )

    // Ariana != John: observer is notified
    expect(mc2.called).toBe(true)
    expect(mo.called).toBe(true)

    mo.called = false
    mc1.called = false
    mc2.called = false

    p.username = "Mary"
    // There are observers, value computed, but did not change.
    expect(mo.called).toBe(false)
    expect(mc1.called).toBe(false)
    expect(mc2.called).toBe(true)
  })

  it("Compute should work with observers", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    p.name = computed(
      () => {
        p.username ++ " is OK"
      },
    )
    let name = ref("")
    observe(
      () => {
        name.contents = p.name
      },
    )
    expect(name.contents).toBe("jo is OK")

    p.username = "mary"
    expect(name.contents).toBe("mary is OK")
  })

  it("Computed should behave like a value", () => {
    let p = {name: "John", username: "jo"}
    let p = tilia(p)
    p.name = computed(() => p.username ++ " is OK")
    let name = ref("")
    observe(
      () => {
        name.contents = p.name
      },
    )
    expect(name.contents).toBe("jo is OK")

    p.username = "mary"
    expect(name.contents).toBe("mary is OK")
  })

  it("Should share tracking within the same forest", () => {
    let m = {called: false}
    let p1 = tilia(person())
    let p2 = tilia(person())
    let o = _observe(() => m.called = true)
    expect(p1.address.city).toBe("Truth") // observe 'city'
    _ready(o, true)
    expect(m.called).toBe(false)

    // Shares the same target, and the same proxy root
    p2.other_address = p1.address
    p2.other_address.city = "Love"
    // Should call observer on p1
    expect(m.called).toBe(true)
    // The value changed without proxy call (target is the same).
    expect(p1.address.city).toBe("Love")
    p1.address.city = "Life"
    expect(m.called).toBe(true)
  })

  it("Should share computed between trees", () => {
    let mo = {called: false}
    let src = tilia(person())
    src.name = "Nila"
    let mt = {called: false}
    let trg = tilia({
      name: computed(
        () => {
          mt.called = true
          src.name
        },
      ),
      username: "nil",
    })

    // Here it does not matter if we use p2 or p1, because it will connect
    // to the same root in any case.
    let o = _observe(() => mo.called = true)
    expect(trg.name).toBe("Nila") // observe p2.name
    expect(mt.called).toBe(true) // To get "Nila" in the computed
    mt.called = false
    _ready(o, true)

    expect(mo.called).toBe(false)

    src.name = "Alina"
    // Should call observer of p2
    expect(mo.called).toBe(true)
    // Already called because there is an observer and we notify after rebuild
    expect(mt.called).toBe(true)
    expect(trg.name).toBe("Alina")
  })

  it("Returned object from a computed should be a proxy", () => {
    let p = tilia(person())

    let m = {called: false}
    p.address = computed(
      () => {
        zip: 0,
        city: "Kernel",
      },
    )
    expect(
      () => {
        let o = _observe(() => m.called = true)
        expect(p.address.city).toBe("Kernel")
        _ready(o, true)
      },
    ).not.toThrow()
    p.address.city = "Image"
    expect(m.called).toBe(true)
  })

  it("Should not proxify class instance", () => {
    let p = tilia({date: Date.make()})
    expect(%raw(`p.date instanceof Date`)).toBe(true)
    expect(Tilia._meta(p.date)).toBe(undefined)
    expect(p.date->Date.getMilliseconds).toBe(%raw(`p.date.getMilliseconds()`))
  })

  it("Should allow state machines in observed", () => {
    let (p, setP) = signal(Blank)
    let (auth, setAuth) = signal(NotAuthenticated)
    observe(
      () => {
        switch (p.value, auth.value) {
        | (Blank, Authenticating) => setP(Loading)
        | (Loading, Authenticated) => setP(Loaded)
        | (Loaded, NotAuthenticated) => setP(Blank)
        | _ => ()
        }
      },
    )

    expect(p.value).toEqual(Blank)

    // Update dependency
    setAuth(Authenticating)
    expect(p.value).toBe(Loading)

    // Update dependency
    setAuth(Authenticated)
    expect(p.value).toBe(Loaded)

    setAuth(NotAuthenticated)
    expect(p.value).toBe(Blank)
  })

  let sleep: unit => promise<unit> = async () =>
    %raw(`new Promise(resolve => setTimeout(resolve, 10))`)

  it("should not trigger on setting the same proxied object", () => {
    let p = tilia(person())
    let m = {called: false}
    observe(
      () => {
        expect(p.address.city).toBe("Truth") // observe 'address.city'
        m.called = true
      },
    )
    m.called = false
    p.address = p.address
    expect(m.called).toBe(false)
  })

  it("should not trigger on setting the same target object", () => {
    let q = person()
    let p = tilia(q)
    let m = {called: false}
    observe(
      () => {
        expect(p.address.city).toBe("Truth") // observe 'address.city'
        m.called = true
      },
    )
    m.called = false

    // Same target object
    p.address = q.address
    expect(m.called).toBe(false)
  })

  it("should not trigger observer while in a callback", () => {
    let p = tilia(person())
    let m = {called: false}
    observe(
      () => {
        // observe 'p.address.city'
        expect(p.address.city).toBe(p.address.city)
        m.called = true
      },
    )
    m.called = false

    observe(
      () => {
        expect(m.called).toBe(false)
        p.address.city = "Beauty"
        expect(m.called).toBe(false)
      },
    )
    expect(m.called).toBe(true)
  })

  it("Should disable computed on replace", () => {
    let p1 = tilia({name: "Diana", username: "diana"})
    let p = tilia(person())
    p.name = computed(() => p1.name)
    expect("Diana").toBe(p.name)
    p.name = "Lisa"
    p1.name = "Anabel"
    // Did not update through computed
    expect("Lisa").toBe(p.name)
  })

  it("Should allow replacing computed", () => {
    let p1 = tilia({name: "Diana", username: "diana"})
    let p = tilia(person())
    p.name = computed(() => p1.name)
    expect("Diana").toBe(p.name)
    p.name = computed(() => p1.username)
    expect("diana").toBe(p.name)
    p1.name = "Anabel"
    // Did not update through old computed
    expect("diana").toBe(p.name)
  })

  // ================ EXTRA ================

  it("Should create signal", () => {
    let q = {name: "Linda", username: "linda"}
    let p2 = person()

    let (p, setP) = signal({name: "Noether", username: "emmy"})

    observe(
      () => {
        p2.name = p.value.name
      },
    )
    expect("Noether").toBe(p2.name)
    setP(q)
    expect("Linda").toBe(p2.name)
  })

  it("Should store a mutating value", () => {
    let rec ready = (set: state => unit, user) => SReady({user, logout: () => set(loggedOut(set))})
    and loggedOut = (set: state => unit) => SLoggedOut({loading: () => set(loading(set))})
    and loading = (set: state => unit) => SLoading({loaded: user => set(ready(set, user))})

    let dyn = tilia({
      app: store(loggedOut),
    })

    switch dyn.app {
    | SLoggedOut(app) => app.loading()
    | _ => throw("Not logged out")
    }

    switch dyn.app {
    | SLoading(app) => app.loaded({name: "Alice", username: "alice"})
    | _ => throw("Not loading")
    }

    switch dyn.app {
    | SReady(app) => app.logout()
    | _ => throw("Not ready")
    }

    switch dyn.app {
    | SLoggedOut(_) => ()
    | _ => throw("Not logged out")
    }
  })

  it("Should observe in store setup", () => {
    let val = ref("Dana")
    let setter = ref(s => val := s)
    let url = tilia(ref("Persephone"))

    let dyn = tilia({
      dname: store(
        set => {
          setter := set
          url.contents
        },
      ),
    })
    expect(dyn.dname).toBe("Persephone")
    setter.contents("Anibal")
    expect(dyn.dname).toBe("Anibal")
    url := "Dana"
    expect(dyn.dname).toBe("Dana")
  })

  it("Should remove computed without observers in store setup", () => {
    let val = ref("Dana")
    let setter = ref(s => val := s)

    let dyn = tilia({
      dname: store(
        set => {
          setter := set
          "Anibal"
        },
      ),
    })
    expect(dyn.dname).toBe("Anibal")
    switch getMeta(dyn) {
    | Value(meta) => {
        let n = Map.get(meta.computes, "name")
        // No observers: no computed
        expect(None).toBe(n)
      }
    | _ => throw("Meta is undefined")
    }
  })

  // This is needed to replace a computed with a regular value, from
  // inside the computed.
  it("Computed without observers should be removed", () => {
    let m = {called: false}
    let p = tilia({
      dname: computed(
        () => {
          m.called = true
          "Raphaël"
        },
      ),
    })
    expect(m.called).toBe(false)
    expect(p.dname).toBe("Raphaël")
    expect(m.called).toBe(true)
    m.called = false
    switch getMeta(p) {
    | Value(meta) => expect(Map.get(meta.computes, "dname")).toBe(None)
    | _ => throw("Meta is undefined")
    }
  })

  it("should work with computed in computed", () => {
    let m = {called: false}
    let p1 = tilia(person())
    let p2 = tilia({
      name: computed(
        () => {
          m.called = true
          p1.name ++ " p2"
        },
      ),
      username: "foo",
    })
    let p3 = tilia({
      name: computed(() => p2.name ++ " p3"),
      username: "foo",
    })
    expect(p3.name).toBe("John p2 p3")
    m.called = false
    p1.name = "Kyle"
    p1.name = "Nana"
    expect(m.called).toBe(true)
    expect(p3.name).toBe("Nana p2 p3")
  })

  it("should trigger if changed after cleared", () => {
    let m = {called: false}
    let (data, setData) = signal("Dana")
    // Observer 1 watches the data
    let o1 = _observe(() => m.called = true)
    expect(data.value).toBe("Dana")
    m.called = false

    // Observer 2 watches, and clears which clears the watchers list
    let o2 = _observe(() => ())
    expect(data.value).toBe("Dana")
    _ready(o2, true)
    _clear(o2) // Clears the watchers list

    // Change the data, but nobody is watching it because
    // the watchers list was cleared.
    setData("Lala")

    // Would see Cleared without gc
    _ready(o1, true)
    expect(m.called).toBe(true)
    expect(data.value).toBe("Lala")
  })

  it("should not trigger if unchanged after cleared", () => {
    // Using a long GC, will not trigger

    let m = {called: false}
    let (data, _) = signal("Dana")
    // Observer 1 will watch the data
    let o1 = _observe(() => m.called = true)
    expect(data.value).toBe("Dana")
    m.called = false

    // Observer 2 watches, and clears which clears the watchers list
    let o2 = _observe(() => ())
    expect(data.value).toBe("Dana")
    _ready(o2, true)
    _clear(o2) // Clears the watchers list

    // Would trigger right away without gc
    _ready(o1, true)
    // Did not trigger because the gc protected Clearing.
    expect(m.called).toBe(false)
  })

  it("should trigger with very short gc", () => {
    let ctx = make(~gc=0)
    let signal = ctx.signal
    let _observe = ctx._observe

    let m = {called: false}
    let (data, _) = signal("Dana")
    let (data2, _) = signal("Dana")
    // Observer 1 will watch the data
    let o1 = _observe(() => m.called = true)
    expect(data.value).toBe("Dana")
    m.called = false

    // Observer 2 watches, and clears which clears the watchers list
    let o2 = _observe(() => ())
    expect(data.value).toBe("Dana")
    _ready(o2, true)
    _clear(o2) // Clears the watchers list

    for _ in 1 to 2 {
      // To make the GC advance
      let o2 = _observe(() => ())
      expect(data2.value).toBe("Dana")
      _ready(o2, true)
      _clear(o2) // Clears the watchers list
    }

    // Would trigger right away without gc
    _ready(o1, true)
    // Should not trigger because the value is unchanged.
    expect(m.called).toBe(true)
  })

  it("should stop observing after _done", () => {
    let m = {called: false}
    let p = tilia(person())
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John")
    _done(o)
    expect(p.address.city).toBe("Truth")
    _ready(o, true)
    expect(m.called).toBe(false)
    p.address.city = "Irpin"
    expect(m.called).toBe(false)
    p.name = "Paulina"
    expect(m.called).toBe(true)
  })

  it("should not wrap tilia twice", () => {
    let p = tilia(person())
    expect(tilia(p)).toBe(p)
  })

  it("Should batch operations", () => {
    let m = {called: false}
    let r = make()
    let p = r.tilia(person())
    r.observe(
      () => {
        expect(p.name).toBe(p.name)
        m.called = true
      },
    )->ignore
    m.called = false

    r.batch(
      () => {
        p.name = "Dunia"
        p.name = "Maria"
        p.name = "Muholi"
        expect(m.called).toBe(false)
      },
    )
    expect(m.called).toBe(true)
  })

  it("should allow batch in batch", () => {
    let m = {called: false}
    let {batch, signal, tilia} = make()
    let (s1, setS1) = signal(0)
    let (s2, setS2) = signal(0)
    let (s3, setS3) = signal(0)
    let total = tilia({
      value: computed(
        () => {
          m.called = true
          s1.value + s2.value + s3.value
        },
      ),
    })
    expect(total.value).toBe(0)
    expect(m.called).toBe(true)
    m.called = false

    batch(
      () => {
        setS1(1)
        expect(total.value).toBe(1)
        batch(
          () => {
            setS2(2)
            expect(total.value).toBe(3)
          },
        )
        m.called = false
        expect(total.value).toBe(3)
        expect(m.called).toBe(false)
        setS3(5)
        // Nobody read it since.
        expect(m.called).toBe(false)
      },
    )

    expect(total.value).toBe(8)
    expect(m.called).toBe(true)
  })

  it("should read an up to date computed in a batch and notify once", () => {
    let {batch, observe, signal, tilia} = make()
    let (a, setA) = signal(1)
    let (b, setB) = signal(1)
    let app = tilia({value: computed(() => a.value + b.value)})
    let seen = []
    observe(() => seen->Array.push(app.value))->ignore
    let inside = []

    batch(
      () => {
        setA(10)
        inside->Array.push(app.value)
        setB(20)
        inside->Array.push(app.value)
        expect(seen).toEqual([2])
      },
    )

    expect(inside).toEqual([11, 30])
    expect(seen).toEqual([2, 30])
  })

  it("Should load async source", async () => {
    let m = {called: false}
    let loader = async (url, _previous, set) => {
      // needed to avoid too fast return
      await sleep()
      m.called = true
      switch url {
      | "helena" => set("Helena")
      | "bob" => set("William")
      | _ => set(url ++ " not found")
      }
    }
    let url = tilia(ref("helena"))

    let p = tilia({
      ...person(),
      name: source("", loader(url.contents, ...)),
    })
    expect(m.called).toBe(false)
    expect(p.name).toBe("")
    expect(m.called).toBe(false)

    await sleep()
    expect(m.called).toBe(true)
    m.called = false
    expect(p.name).toBe("Helena")
    url := "bob"
    // Previous value is kept until a new set is called
    expect(p.name).toBe("Helena")

    await sleep()
    expect(p.name).toBe("William")
  })

  it("should load async source with direct value if set called", async () => {
    let m = {called: false}
    let loader = async (prev, set) => {
      m.called = true
      set(prev ++ "+")
    }

    let p = tilia({
      ...person(),
      name: source("Medea", loader),
    })
    expect(p.name).toBe("Medea+")
    expect(m.called).toBe(true)
    // No observers, computed should be removed
    switch getMeta(p) {
    | Value(meta) => {
        let n = Map.get(meta.computes, "name")
        expect(None).toBe(n)
      }
    | _ => throw("Meta is undefined")
    }
  })

  it("Should load source with null initial value", async () => {
    let loader = async (_prev, set: nullable<person> => unit) => {
      await sleep()
      set(Value(person()))
    }

    let init: nullable<person> = Null
    let c = tilia({
      contents: source(init, loader),
    })
    expect(c.contents === Null).toBe(true)

    await sleep()
    switch c.contents {
    | Value(p) => expect(p.name).toBe("John")
    | _ => throw("Expected person")
    }
  })

  it("Should wrap readonly value", () => {
    let p = person()
    let app = tilia({
      form: readonly(p),
    })
    expect(app.form.data).toBe(p) // Direct equality: no proxy
    expect(
      () => {
        %raw(`app.form.data = person()`)
      },
    ).toThrow()
    expect(app.form.data).toBe(p)
  })

  it("Should use carve to derive state", () => {
    let p = carve(
      ({derived}) => {
        username: "jo",
        name: derived((p: user) => p.username ++ " is OK"),
      },
    )
    expect(p.name).toBe("jo is OK")
  })

  it("Should replace non-observing derived with computed", () => {
    let m = {called: false}
    let p = carve(
      ({derived}) => {
        username: "jo",
        name: derived(
          p => {
            m.called = true
            computed(() => p.username ++ " is OK")
          },
        ),
      },
    )
    expect(m.called).toBe(false)
    expect(p.name).toBe("jo is OK")
    expect(m.called).toBe(true)
    m.called = false
    p.username = "mary"
    expect(p.name).toBe("mary is OK")
    expect(m.called).toBe(false)
  })

  it("Should replace observing derived with computed", () => {
    let m = {called: false}
    let p = carve(
      ({derived}) => {
        username: "jo",
        name: derived(
          p => {
            m.called = true
            expect(p.username).toBe(p.username)
            computed(() => p.username ++ " is OK")
          },
        ),
      },
    )
    expect(m.called).toBe(false)
    expect(p.name).toBe("jo is OK")
    expect(m.called).toBe(true)
    m.called = false
    p.username = "mary"
    expect(p.name).toBe("mary is OK")
    expect(m.called).toBe(false)
  })

  it("Should use source for recursive derived", () => {
    let p = carve(
      ({derived}) => {
        name: "Alice",
        username: derived(
          (p: user) => {
            source(
              "lila",
              (_prev, set) => {
                switch (p.name, p.username) {
                | ("Alice", "lila") => set("Alice(lila) is OK")
                | ("Alice", "mary") => set("Alice(mary) is OK")
                | _ => set(p.name ++ " is OK")
                }
              },
            )
          },
        ),
      },
    )
    expect(p.username).toBe("Alice(lila) is OK")
    p.name = "Kevin"
    expect(p.username).toBe("Kevin is OK")
    p.name = "Bob"
  })

  it("Should derive signal", () => {
    let (a, setA) = signal(0)
    let (b, setB) = signal(0)
    let c = derived(() => a.value + b.value)
    expect(c.value).toBe(0)
    setA(1)
    expect(c.value).toBe(1)
    setB(2)
    expect(c.value).toBe(3)
  })

  it("Should watch and react to changes", () => {
    let m = {called: false}
    let (p, setP) = signal(1)
    let (q, setQ) = signal(2)
    let clear = Tilia.watch(
      () => p.value,
      v => {
        m.called = true
        setQ(q.value + v)
      },
    )
    expect(q.value).toBe(2)
    expect(m.called).toBe(false)
    setQ(3)
    expect(m.called).toBe(false)
    setP(4)
    expect(m.called).toBe(true)
    expect(q.value).toBe(7)

    m.called = false
    clear()
    setP(5)
    expect(m.called).toBe(false)
  })

  it("Should clear watch before the first change", () => {
    let calls = ref(0)
    let (p, setP) = signal(1)
    let clear = Tilia.watch(
      () => p.value,
      _ => calls := calls.contents + 1,
    )

    clear()
    setP(2)
    expect(calls.contents).toBe(0)
  })

  it("Should not retrigger watch when mutating captured value", () => {
    let calls = ref(0)
    let (p, setP) = signal(0)
    watch(
      () => p.value,
      v => {
        calls := calls.contents + 1
        if v < 10 {
          setP(v + 10)
        }
      },
    )
    expect(calls.contents).toBe(0)
    expect(p.value).toBe(0)
    setP(1)
    expect(calls.contents).toBe(1)
    expect(p.value).toBe(11)
    setP(2)
    expect(calls.contents).toBe(2)
    expect(p.value).toBe(12)
  })

  it("Should batch changes in watch effect", () => {
    let (count, setCount) = signal(0)
    let (p, setP) = signal(1)
    let (q, setQ) = signal(2)
    watch(
      () => (p.value, q.value),
      _ => {
        setCount(count.value + 1)
      },
    )
    let (x, setX) = signal(0)
    watch(
      () => x.value,
      _ => {
        setP(p.value + 1)
        setQ(q.value + 1)
      },
    )
    expect(count.value).toBe(0)
    setX(1)
    expect(count.value).toBe(1)
    setX(2)
    expect(count.value).toBe(2)
  })

  it("Should lift signal", () => {
    let (s, setS) = signal(0)
    let obj = tilia({
      nb1: 0,
      nb2: lift(s),
    })
    expect(obj.nb2).toBe(0)
    setS(1)
    expect(obj.nb2).toBe(1)
  })

  module ErrorLog = {
    let silent: unit => unit = %raw(`function (e) {
  console.errorOrig = console.error;
  console.error = function () {};
}`)

    let reraise: 'a => 'b = %raw(`function (e) {
  throw e
}`)

    let restore: unit => unit = %raw(`function (e) {
  console.error = console.errorOrig || console.error;
  delete console.errorOrig;
}`)
  }

  it("Should not lock root on crash in computed", () => {
    ErrorLog.silent()
    try {
      let m = {called: false}
      let cm = {called: false}
      let p = tilia(person())

      observe(
        () => {
          expect(p.name).toBe(p.name)
          m.called = true
        },
      )
      m.called = false

      let (x, setX) = signal("X")
      let bad = derived(
        () =>
          switch x.value {
          | "crash" => throw("Crash machine!")
          | _ => x.value
          },
      )
      try {
        setX("crash")
        // read
        Console.log(bad.value)
        Console.log("CONTINUE")
      } catch {
      | _ => cm.called = true
      }
      expect(cm.called).toBe(true)

      let meta = getMeta(p)
      switch meta {
      | Value(meta) =>
        switch meta.root.observer {
        | Value(_) => throw("Root is locked by observer")
        | _ => ()
        }
      | _ => throw("Meta is undefined")
      }

      p.name = "Nana"
      // Observer working
      expect(m.called).toBe(true)
      ErrorLog.restore()
    } catch {
    | e =>
      ErrorLog.restore()
      ErrorLog.reraise(e)
    }
  })

  // After a throw, a later change must still notify.
  let survives = (breaks: (tilia, address) => unit) => {
    ErrorLog.silent()
    let r = make()
    let s = r.tilia({city: "Lugano", zip: 0})
    let m = {count: 0}
    let zip = ref(0)
    r.observe(
      () => {
        zip := s.zip
        m.count = m.count + 1
      },
    )->ignore
    try breaks(r, s) catch {
    | _ => ()
    }
    ErrorLog.restore()
    let count = m.count
    s.zip = 1
    expect(m.count).toBe(count + 1)
  }

  it("Should notify after a watch effect throws", () => {
    survives((r, s) => {
      r.watch(() => s.city, _ => throw("boom"))->ignore
      s.city = "Bern"
    })
  })

  it("Should notify after a batch callback throws", () => {
    survives((r, s) =>
      r.batch(
        () => {
          s.city = "Bern"
          throw("boom")
        },
      )
    )
  })

  it("Should notify after a watch capture throws", () => {
    survives((r, s) => {
      r.watch(
        () =>
          switch s.city {
          | "Bern" => throw("boom")
          | city => city
          },
        _ => (),
      )->ignore
      s.city = "Bern"
    })
  })

  it("Should notify after a render stops before its end", () => {
    survives((r, s) => {
      // A render starts, reads and throws: no _done, no _ready.
      r._observe(() => ())->ignore
      let city = ref("")
      city := s.city
    })
  })

  it("Should track the reads after a write in a render", () => {
    let r = make()
    let s = r.tilia({city: "Lugano", zip: 0})
    let cities = []
    r.observe(() => cities->Array.push(s.city))->ignore
    let m = {count: 0}
    let o = r._observe(() => m.count = m.count + 1)
    s.city = "Bern"
    let zip = ref(-1)
    zip := s.zip
    _done(o)
    _ready(o, true)
    s.zip = 1
    expect(cities).toEqual(["Lugano", "Bern"])
    expect(m.count).toBe(1)
  })

  it("Should load source", () => {
    let loader = (url, previous, set) => {
      switch url.value {
      | "helena" => set(previous ++ "+Helena")
      | "bob" => set(previous ++ "+William")
      | _ => set(url.value ++ " not found")
      }
    }

    let (url, setUrl) = signal("helena")
    let p = tilia({
      ...person(),
      name: source("Medea", loader(url, ...)),
    })
    expect(p.name).toBe("Medea+Helena")
    setUrl("bob")
    expect(p.name).toBe("Medea+Helena+William")
    setUrl("helena")
    expect(p.name).toBe("Medea+Helena+William+Helena")
  })

  it("Should allow derived inside source", () => {
    let m = {called: false}
    let (x, setX) = signal("A")
    let loader = p => {
      m.called = true
      switch x.value {
      | "A" =>
        (previous, set) =>
          switch p.susername {
          | "jo" => set(previous ++ "+Jo")
          | "mary" => set(previous ++ "+Mary")
          | _ => set(p.susername ++ " not found")
          }
      | _ => (previous, set) => set(previous ++ "+B")
      }
    }
    let p = carve(
      ({derived}) => {
        susername: "jo",
        sname: source("Medea", derived(loader)),
        address: person().address,
      },
    )
    expect(m.called).toBe(false)
    expect(p.sname).toBe("Medea+Jo")
    expect(m.called).toBe(true)
    m.called = false

    p.susername = "mary"
    expect(p.sname).toBe("Medea+Jo+Mary")

    p.susername = "jo"
    expect(p.sname).toBe("Medea+Jo+Mary+Jo")

    // Disable with setX
    setX("B")
    expect(p.sname).toBe("Medea+Jo+Mary+Jo+B")

    m.called = false
    p.susername = "bob"
    expect(p.sname).toBe("Medea+Jo+Mary+Jo+B")
    expect(m.called).toBe(false)
  })

  it("Should allow derived inside store", () => {
    let m = {called: false}
    let (x, setX) = signal("A")
    let loader = p => {
      m.called = true
      switch x.value {
      | "A" =>
        _ =>
          switch p.susername {
          | "jo" => "Jo"
          | "mary" => "Mary"
          | _ => p.susername ++ " not found"
          }
      | _ => _ => "B"
      }
    }
    let p = carve(
      ({derived}) => {
        susername: "jo",
        sname: store(derived(loader)),
        address: person().address,
      },
    )
    expect(m.called).toBe(false)
    expect(p.sname).toBe("Jo")
    expect(m.called).toBe(true)
    m.called = false

    p.susername = "mary"
    expect(p.sname).toBe("Mary")

    p.susername = "jo"
    expect(p.sname).toBe("Jo")
    expect(m.called).toBe(false)

    // Disable with setX
    setX("B")
    expect(p.sname).toBe("B")
    expect(m.called).toBe(true)

    m.called = false
    p.susername = "bob"
    expect(p.sname).toBe("B")
    expect(m.called).toBe(false)
  })

  it("should return helpful error on computed use outside of tilia object", () => {
    let x = ref(0.)
    let s = derived(() => 4.)
    // Anti pattern ! Do not store computed value in variable.
    let c = computed(() => s.value *. 2.)
    // Zombie zone: extended glue zone.
    expect(
      () => {
        x.contents = c *. 2.
      },
    ).toThrow(
      ~message="Cannot modify or access the value of an orphan computation. See https://tiliajs.dev/errors#orphan",
    )
  })

  // === Observer back-propagation (domino effect) tests ===

  it("Should leave 0 observers on upstream after clearing last downstream observer", () => {
    let query = tilia({value: "initial value"})

    let p = tilia({
      label: computed(() => "computed: " ++ query.value),
    })

    // Read to install the computed
    expect(p.label).toBe("computed: initial value")

    // Terminal observer watches p.label
    let m = {called: false}
    let o = _observe(() => m.called = true)
    expect(p.label).toBe("computed: initial value")
    _ready(o, true)

    // Query's "value" should have 1 observer (the computed's internal one)
    switch getMeta(query) {
    | Value(meta) => {
        let w = Option.getOrThrow(Map.get(meta.observed, "value"))
        expect(1).toBe(Set.size(w.observers))
      }
    | _ => throw("Meta is undefined")
    }

    expect(m.called).toBe(false)

    // Clear terminal observer (simulating component unmount)
    _clear(o)

    // The computed should notice it has 0 downstream observers and
    // clear its own internal observer from query.value, producing 0.
    // If the domino effect is missing, this will still be 1.
    switch getMeta(query) {
    | Value(meta) => {
        let w = Map.get(meta.observed, "value")
        switch w {
        | Some(w) =>
          let count = Set.size(w.observers)
          expect(count).toBe(0)
        | None => () // GC already removed the watcher entirely
        }
      }
    | _ => throw("Meta is undefined")
    }
  })

  it("Should not re-trigger computed after all downstream observers are cleared", () => {
    let query = tilia({value: "initial value"})

    let calls = ref(0)
    let p = tilia({
      label: computed(
        () => {
          calls := calls.contents + 1
          "computed: " ++ query.value
        },
      ),
    })

    // Read to install the computed
    expect(p.label).toBe("computed: initial value")
    expect(calls.contents).toBe(1)

    // Terminal observer watches p.label
    let m = {called: false}
    let o = _observe(() => m.called = true)
    expect(p.label).toBe("computed: initial value")
    _ready(o, true)
    // Second read should be cached, no extra call
    expect(calls.contents).toBe(1)

    // Clear terminal observer
    _clear(o)

    // Change the upstream value
    query.value = "changed value"

    // If the domino effect works and the computed entered cold state,
    // the computed should NOT be called again and computedCalls stays at 1.
    // If it's still warm, it will be called (computedCalls goes to 2).
    // This assertion reveals whether the computed stays warm after losing observers.
    expect(calls.contents).toBe(1)
  })

  // A parent redraws the only leaf that reads a computed: React clears the
  // old observer before the new one is ready.
  it("Should notify a new observer of a computed after the old observer is cleared", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({label: computed(() => "computed: " ++ query.value)})

    let m1 = {called: false}
    let o1 = _observe(() => m1.called = true)
    expect(p.label).toBe("computed: initial value")
    _ready(o1, true)

    let m2 = {called: false}
    let o2 = _observe(() => m2.called = true)
    expect(p.label).toBe("computed: initial value")
    _clear(o1)
    _ready(o2, true)
    // Unchanged value: no extra render
    expect(m2.called).toBe(false)

    query.value = "changed value"
    expect(m2.called).toBe(true)
    expect(p.label).toBe("computed: changed value")
  })

  // React strict mode
  it("Should notify after ready, clear, ready on a computed", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({label: computed(() => "computed: " ++ query.value)})

    let m = {called: false}
    let o = _observe(() => m.called = true)
    expect(p.label).toBe("computed: initial value")
    _ready(o, true)
    _clear(o)
    _ready(o, true)
    expect(m.called).toBe(false)

    query.value = "changed value"
    expect(m.called).toBe(true)
    expect(p.label).toBe("computed: changed value")
  })

  it("Should notify a new observer when a pruned computed changed before ready", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({label: computed(() => "computed: " ++ query.value)})

    let o1 = _observe(() => ())
    expect(p.label).toBe("computed: initial value")
    _ready(o1, true)

    let m2 = {called: false}
    let o2 = _observe(() => m2.called = true)
    expect(p.label).toBe("computed: initial value")
    _clear(o1)
    // The computed is cold: this change does not rebuild it
    query.value = "changed value"
    _ready(o2, true)
    // o2 rendered the old value
    expect(m2.called).toBe(true)
    expect(p.label).toBe("computed: changed value")
  })

  // A rebuild returns a new array: warm must keep the value instead.
  it("Should keep a computed array after ready, clear, ready", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({items: computed(() => [query.value])})

    let m = {called: false}
    let o = _observe(() => m.called = true)
    let items = p.items
    _ready(o, true)
    _clear(o)
    _ready(o, true)
    expect(m.called).toBe(false)
    expect(p.items === items).toBe(true)

    query.value = "changed value"
    expect(m.called).toBe(true)
    expect(p.items).toEqual(["changed value"])
  })

  it("Should keep a computed array for a new observer after the old observer is cleared", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({items: computed(() => [query.value])})

    let o1 = _observe(() => ())
    expect(p.items).toEqual(["initial value"])
    _ready(o1, true)

    let m2 = {called: false}
    let o2 = _observe(() => m2.called = true)
    let items = p.items
    _clear(o1)
    _ready(o2, true)
    expect(m2.called).toBe(false)
    expect(p.items === items).toBe(true)

    query.value = "changed value"
    expect(m2.called).toBe(true)
    expect(p.items).toEqual(["changed value"])
  })

  it("Should notify a new observer when a pruned computed array changed before ready", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({items: computed(() => [query.value])})

    let o1 = _observe(() => ())
    expect(p.items).toEqual(["initial value"])
    _ready(o1, true)

    let m2 = {called: false}
    let o2 = _observe(() => m2.called = true)
    expect(p.items).toEqual(["initial value"])
    _clear(o1)
    query.value = "changed value"
    _ready(o2, true)
    expect(m2.called).toBe(true)
    expect(p.items).toEqual(["changed value"])
  })

  it("Should rebuild a pruned computed array on read after a change", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({items: computed(() => [query.value])})

    let o = _observe(() => ())
    expect(p.items).toEqual(["initial value"])
    _ready(o, true)
    _clear(o)
    query.value = "changed value"
    expect(p.items).toEqual(["changed value"])
  })

  it("Should keep a nested computed array after ready, clear, ready", () => {
    let query = tilia({value: "initial value"})
    let p = tilia({
      items: computed(() => [query.value]),
    })
    let q = tilia({first: computed(() => p.items)})

    let m = {called: false}
    let o = _observe(() => m.called = true)
    let first = q.first
    _ready(o, true)
    _clear(o)
    _ready(o, true)
    expect(m.called).toBe(false)
    expect(q.first === first).toBe(true)

    query.value = "changed value"
    expect(m.called).toBe(true)
    expect(q.first).toEqual(["changed value"])
  })

  // === _canopy developer helper ===

  it("Should list keys without observers in _canopy idle set", () => {
    let table = TestObject.make()
    TestObject.set(table, "todo-1", "Buy milk")
    TestObject.set(table, "todo-2", "Walk dog")
    let rows = tilia(table)

    let c = _canopy(rows)

    expect(Set.size(c.live)).toBe(0)
    expect(Set.size(c.idle)).toBe(2)
    expect(c.idle->Set.has("todo-1")).toBe(true)
    expect(c.idle->Set.has("todo-2")).toBe(true)
  })

  it("Should list observed keys in _canopy live set", () => {
    let table = TestObject.make()
    TestObject.set(table, "todo-1", "Buy milk")
    TestObject.set(table, "todo-2", "Walk dog")
    let rows = tilia(table)

    let m = {called: false}
    let o = _observe(() => m.called = true)
    expect(TestObject.get(rows, "todo-1")).toBe("Buy milk")
    _ready(o, true)

    let c = _canopy(rows)

    expect(Set.size(c.live)).toBe(1)
    expect(Set.size(c.idle)).toBe(1)
    expect(c.live->Set.has("todo-1")).toBe(true)
    expect(c.idle->Set.has("todo-2")).toBe(true)

    _clear(o)

    let c = _canopy(rows)

    expect(Set.size(c.live)).toBe(0)
    expect(Set.size(c.idle)).toBe(2)
    expect(c.idle->Set.has("todo-1")).toBe(true)
    expect(c.idle->Set.has("todo-2")).toBe(true)
  })

  it("Should only list current keys in _canopy", () => {
    let table = TestObject.make()
    TestObject.set(table, "todo-1", "Buy milk")
    TestObject.set(table, "todo-2", "Walk dog")
    let rows = tilia(table)

    TestObject.remove(rows, "todo-2")

    let c = _canopy(rows)

    expect(Set.size(c.live)).toBe(0)
    expect(Set.size(c.idle)).toBe(1)
    expect(c.idle->Set.has("todo-1")).toBe(true)
    expect(c.idle->Set.has("todo-2")).toBe(false)
  })

  // A failed computed must not be called again: it is replaced by a stub that
  // rethrows the original error, so the error surfaces to every reader
  // (writing the key replaces the stub and clears the failure).
  it("Should not re-run a failing computed and surface the error", () => {
    let m: counter = {count: 0}
    let p = carve(({derived}) => {
      boom: derived((_: blown) => {
        m.count = m.count + 1
        throw("boom")
      }),
      twice: derived((p: blown) => p.boom ++ p.boom),
    })
    let read: (blown, string) => string = %raw(`(o, k) => o[k]`)
    expect(() => read(p, "twice")).toThrow(~message="boom")
    expect(() => read(p, "boom")).toThrow(~message="boom")
    expect(m.count).toBe(1)
  })
  // A read hands back what the target answered. A target with a setter, or
  // one that is itself a proxy, would see a write nobody made.
  it("Should not write to the target on read", () => {
    let m: counter = {count: 0}
    let target: {..} = %raw(`m => {
      const child = {name: "Ada"}
      return new Proxy({child}, {
        set: (o, k, v) => {
          m.count = m.count + 1
          return Reflect.set(o, k, v)
        },
      })
    }`)(m)
    let p = tilia(target)
    expect(p["child"]["name"]).toBe("Ada")
    expect(m.count).toBe(0)
  })

  // === One queue of notifications ===

  it("Should never run an observer after its end", () => {
    let runs = stop => {
      let r = make()
      let (s, set) = r.signal(1)
      let seen = []
      stop(r, s, set, seen)
      set(3)
      seen
    }
    // After a write in the same batch
    expect(
      runs((r, s, set, seen) => {
        let cancel = r.observe(() => seen->Array.push(s.value))
        r.batch(
          () => {
            set(2)
            cancel()
          },
        )
      }),
    ).toEqual([1])
    // By an observer that the same write woke
    expect(
      runs((r, s, set, seen) => {
        let cancel = ref(() => ())
        r.observe(
          () =>
            if s.value === 2 {
              cancel.contents()
            },
        )->ignore
        cancel := r.observe(() => seen->Array.push(s.value))
        set(2)
      }),
    ).toEqual([1])
    // By itself
    expect(
      runs((r, s, set, seen) => {
        let cancel = ref(() => ())
        cancel :=
          r.observe(
            () => {
              seen->Array.push(s.value)
              if s.value === 2 {
                cancel.contents()
              }
            },
          )
        set(2)
      }),
    ).toEqual([1, 2])
    // By the effect of a watch
    expect(
      runs((r, s, set, seen) => {
        let cancel = ref(() => ())
        cancel :=
          r.watch(
            () => s.value,
            v => {
              seen->Array.push(v)
              cancel.contents()
            },
          )
        set(2)
      }),
    ).toEqual([2])
  })

  // Runs fn without its logs and returns the message of its error.
  let message: (unit => unit) => string = %raw(`fn => {
    const error = console.error
    console.error = () => {}
    try { fn(); return "" } catch (e) { return e.message ?? e } finally { console.error = error }
  }`)

  it("Should notify the other observers when a computed throws", () => {
    let r = make()
    let (s, set) = r.signal(1)
    let bad = r.derived(() => s.value === 2 ? throw("boom") : s.value)
    let seen = []
    r.observe(() => read(bad.value))->ignore
    r.observe(() => seen->Array.push(s.value))->ignore
    expect(message(() => set(2))).toBe("boom")
    set(3)
    expect(seen).toEqual([1, 2, 3])
  })

  it("Should keep the subscriptions of a render when a pruned computed throws", () => {
    let r = make()
    let (s, set) = r.signal(1)
    let (other, setOther) = r.signal(1)
    let bad = r.derived(() => s.value === 2 ? throw("boom") : s.value)
    let first = r._observe(() => ())
    read(bad.value)
    _done(first)
    _ready(first, true)
    let m = {called: false}
    let second = r._observe(() => m.called = true)
    read(bad.value)
    read(other.value)
    _done(second)
    _clear(first)
    set(2)
    // The error is for the render, and not for the next write.
    expect(message(() => _ready(second, true))).toBe("boom")
    setOther(2)
    expect(m.called).toBe(true)
  })

  it("Should keep a new observer when another one throws", () => {
    let r = make()
    let (bad, setBad) = r.signal(false)
    let (s, set) = r.signal(1)
    let seen = []
    r.observe(
      () =>
        if bad.value {
          throw("boom")
        },
    )->ignore
    let text = message(
      () =>
        r.observe(
          () => {
            setBad(true)
            seen->Array.push(s.value)
          },
        )->ignore,
    )
    expect(text).toBe("boom")
    set(2)
    expect(seen).toEqual([1, 2])
  })

  it("Should surface an error that is not an object", () => {
    let r = make()
    let (s, set) = r.signal(1)
    r.observe(() => s.value === 2 ? %raw(`(() => { throw "text" })()`) : ())->ignore
    expect(message(() => set(2))).toBe("text")
  })

  it("Should notify the writes of a batch that throws", () => {
    let r = make()
    let (s, set) = r.signal(1)
    let seen = []
    r.observe(() => seen->Array.push(s.value))->ignore
    let text = message(
      () =>
        r.batch(
          () => {
            set(2)
            throw("boom")
          },
        ),
    )
    expect(text).toBe("boom")
    expect(seen).toEqual([1, 2])
  })

  it("Should throw the error of the batch before the error of an observer", () => {
    let r = make()
    let (s, set) = r.signal(1)
    r.observe(() => s.value === 2 ? throw("observer") : ())->ignore
    let text = message(
      () =>
        r.batch(
          () => {
            set(2)
            throw("batch")
          },
        ),
    )
    expect(text).toBe("batch")
  })

  it("Should flush to the end when the console throws", () => {
    let r = make()
    let (s, set) = r.signal(1)
    let seen = []
    r.observe(() => s.value === 2 ? throw("boom") : ())->ignore
    r.observe(() => seen->Array.push(s.value))->ignore
    let quiet: (unit => unit) => unit = %raw(`fn => {
      const error = console.error
      console.error = () => { throw new Error("console") }
      try { fn() } catch {} finally { console.error = error }
    }`)
    quiet(() => set(2))
    set(3)
    expect(seen).toEqual([1, 2, 3])
  })

  it("Should keep the batch and the flush after _canopy", () => {
    let r = make()
    let (a, setA) = r.signal(0)
    let (b, setB) = r.signal(0)
    let seen = []
    let calm = {count: 0}
    r.observe(() => seen->Array.push(a.value + b.value))->ignore
    r.batch(
      () => {
        setA(1)
        _canopy(a)->ignore
        setA(2)
        setB(2)
      },
    )
    expect(seen).toEqual([0, 1, 4])
    // In an observer, after the error of another one
    r.observe(() => a.value === 3 ? throw("boom") : ())->ignore
    r.observe(
      () => {
        _canopy(b)->ignore
        calm.count = calm.count + a.value
      },
    )->ignore
    r.observe(() => seen->Array.push(a.value))->ignore
    expect(message(() => setA(3))).toBe("boom")
    setA(4)
    expect(calm.count).toBe(2 + 3 + 4)
    expect(seen->Array.at(-1)).toEqual(Some(4))
  })

  it("Should end a flush where two observers wake each other", () => {
    let r = make()
    let (a, setA) = r.signal(0)
    let (b, setB) = r.signal(0)
    r.observe(() => setB(a.value + 1))->ignore
    let text = message(() => r.observe(() => setA(b.value + 1))->ignore)
    expect(text).toBe("tilia: observers wake each other without end")
    // The context still works.
    let seen = []
    r.observe(() => seen->Array.push(a.value))->ignore
    setA(-1)
    expect(seen->Array.at(-1)).toEqual(Some(-1))
  })

  it("Should keep a value that replaces a computed after a write in a batch", () => {
    let r = make()
    let (s, set) = r.signal("a")
    let p = r.tilia({city: computed(() => s.value), zip: 0})
    let seen = []
    r.observe(() => seen->Array.push(p.city))->ignore
    r.batch(
      () => {
        set("b")
        p.city = "mine"
      },
    )
    expect(p.city).toBe("mine")
    expect(seen).toEqual(["a", "mine"])
  })

  it("Should not show an old computed value to an observer", () => {
    let r = make()
    let a = r.tilia({count: 1})
    let b = r.tilia({count: 1})
    let ten = r.derived(
      () => {
        read(b.count)
        a.count * 10
      },
    )
    let seen = []
    r.observe(() => seen->Array.push((a.count, ten.value)))->ignore
    // The computed observes again, after the observer.
    b.count = 2
    r.batch(() => a.count = 2)
    expect(seen).toEqual([(1, 10), (2, 20)])
  })

  it("Should not retrigger watch by its own write through a computed", () => {
    let r = make()
    let (s, set) = r.signal(1)
    let ten = r.derived(() => s.value * 10)
    let seen = []
    r.watch(
      () => ten.value,
      v => {
        seen->Array.push(v)
        if Array.length(seen) < 5 {
          set(s.value + 1)
        }
      },
    )->ignore
    set(2)
    expect(seen).toEqual([20])
    // Another write
    set(5)
    expect(seen).toEqual([20, 50])
  })

  // === Keys ===

  let keysAfter = change => {
    let r = make()
    let o = r.tilia(TestObject.make())
    TestObject.set(o, "a", "1")
    let seen = []
    r.observe(() => seen->Array.push(TestObject.keys(o)->Array.join(",")))->ignore
    change(o)
    seen
  }

  it("Should notify a reader of the keys on key deletion", () => {
    expect(keysAfter(o => TestObject.remove(o, "a"))).toEqual(["a", ""])
    // No key, no change
    expect(keysAfter(o => TestObject.remove(o, "b"))).toEqual(["a"])
  })

  it("Should notify a reader of the keys of a new computed", () => {
    expect(keysAfter(o => TestObject.set(o, "b", computed(() => "2")))).toEqual(["a", "a,b"])
  })

  it("Should notify a reader of the keys of a new key named as a method", () => {
    expect(keysAfter(o => TestObject.set(o, "toString", "1"))).toEqual(["a", "a,toString"])
  })

  it("Should run a reader of a key and of the keys once on key deletion", () => {
    let r = make()
    let o = r.tilia(TestObject.make())
    TestObject.set(o, "a", "1")
    let m = {count: 0}
    r.observe(
      () => {
        TestObject.keys(o)->Array.forEach(k => read(TestObject.get(o, k)))
        m.count = m.count + 1
      },
    )->ignore
    TestObject.remove(o, "a")
    expect(m.count).toBe(2)
  })

  it("Should add a key with an undefined value", () => {
    expect(keysAfter(o => TestObject.set(o, "b", %raw(`undefined`)))).toEqual(["a", "a,b"])
    let list: array<option<int>> = tilia([])
    list->Array.push(None)
    expect(list).toEqual([None])
  })

  it("Should notify a reader of an entry when the length removes it", () => {
    let r = make()
    let list = r.tilia(["a", "b"])
    let seen = []
    r.observe(() => seen->Array.push(list[1]))->ignore
    %raw(`list.length = 1`)->ignore
    expect(seen).toEqual([Some("b"), None])
  })

  it("Should run a watch once when an array method removes an entry", () => {
    let r = make()
    let list = r.tilia(["a", "b", "c"])
    let seen = []
    r.watch(() => Array.length(list), v => seen->Array.push(v))->ignore
    let last = {count: 0}
    r.watch(() => list[2], _ => last.count = last.count + 1)->ignore
    list->Array.pop->ignore
    list->Array.shift->ignore
    expect(seen).toEqual([2, 1])
    expect(last.count).toBe(1)
  })

  it("Should not notify a reader of a missing key that is set to undefined", () => {
    let r = make()
    let o = r.tilia(TestObject.make())
    let m = {count: 0}
    r.watch(() => TestObject.get(o, "a"), _ => m.count = m.count + 1)->ignore
    TestObject.set(o, "a", %raw(`undefined`))
    expect(m.count).toBe(0)
  })

  it("should not trigger on setting the proxy that the key holds", () => {
    let r = make()
    let p = r.tilia(person())
    let a = r.tilia({city: "Truth", zip: 1})
    p.address = a
    let m = {count: 0}
    r.observe(
      () => {
        read(p.address)
        m.count = m.count + 1
      },
    )->ignore
    p.address = a
    expect(m.count).toBe(1)
  })

  // === Renders and setters ===

  it("Should notify a render when a computed replaces a value before ready", () => {
    let p = tilia({name: "John", username: "jo"})
    let m = {called: false}
    let o = _observe(() => m.called = true)
    expect(p.name).toBe("John")
    _done(o)
    p.name = computed(() => p.username)
    _ready(o, true)
    expect(m.called).toBe(true)
  })
})
