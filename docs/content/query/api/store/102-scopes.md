---
name: scopes
slug: scopes
kind: value
module: core
since: "0.3"
sort: 102
summary: Keep whole parts of the data on this device.
tags: []
signature.ts: "scopes?: Scopes"
signature.res: "scopes?: scopes"
label: store.scopes
---

`scopes` holds the [Scopes](api.html#scopes-type) of the [Store](api.html#store-type) handle. A scope is a part of the data that the app names, such as one deck. [ScopeConfig](api.html#scope-config-type) says which scope a query asks in, and how the backend sends it.

Without it, a device remembers the answers to the questions it was asked. A kept scope has every row, so the device answers any query in it with no network, also one that nobody asked before. The claim is `local`, and `fresh` while the backend sends each change.

`scopes` is absent when the store runs in the page. That is the case in an app that is not built as a PWA with [tiliaQuery](api.html#vite-plugin), and in a browser with no `SharedWorker`. Each tab then has its own store on the same storage, and one could put an old row over a newer one.

A choice to keep a scope survives a restart when the store has a `persist`.

An app has one store for all its rows. With several, a kept scope has a follow and a stamp in each, and no transaction covers them together.

```typescript
// "Keep on this device", in the menu of a deck. The switch is not there when
// the store cannot keep a deck. `kept` is reactive: the label changes when
// the download ends, in every open tab.
const keepSwitch = (deck: string) => {
  const { scopes } = store;
  if (!scopes) return null;
  const claim = scopes.kept[deck];
  return toggle({
    on: claim !== undefined,
    label: claim === "partial" ? "Downloading" : "Keep on this device",
    change: (on) => (on ? scopes.keep(deck) : scopes.release(deck)),
  });
};
```

```rescript
// "Keep on this device", in the menu of a deck. The switch is not there when
// the store cannot keep a deck. `kept` is reactive: the label changes when
// the download ends, in every open tab.
let keepSwitch = deck =>
  store.scopes->Option.map(scopes => {
    let claim = scopes.kept->Dict.get(deck)
    toggle({
      on: claim !== None,
      label: claim === Some(Partial) ? "Downloading" : "Keep on this device",
      change: on => on ? scopes.keep(deck) : scopes.release(deck),
    })
  })
```
