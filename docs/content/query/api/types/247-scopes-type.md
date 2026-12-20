---
name: Scopes
slug: scopes-type
kind: type
module: core
since: "0.3"
sort: 247
summary: Choose the scopes that this device keeps whole.
tags: []
signature.ts: |-
  type Scopes = {
    kept: { readonly [scope: string]: Claim | undefined },
    keep: (scope: string) => void,
    release: (scope: string) => void,
    drop: (scope: string) => void
  }
signature.res: |-
  type scopes = {
    kept: dict<claim>,
    keep: string => unit,
    release: string => unit,
    drop: string => unit,
  }
label: Scopes
---

`Scopes` is what [store.scopes](api.html#scopes) offers when the store can keep a scope. It is the same in every tab.

- `kept` lists each kept scope with the [Claim](api.html#claim-type) of its queries: `partial` while it downloads, `local` when it is complete, `fresh` while the backend sends each change. A scope that is not kept is not in it. `kept` is empty until the worker answers, and a change can replace it, so read `scopes.kept` in an observer each time.
- `keep(scope)` downloads the scope and follows its changes. Until the download ends, a query in the scope is answered as any other. Decide what to keep from the app's own list of rights, never from what is missing in `kept`: a scope that the backend calls [lost](api.html#follow-channel-type) would be kept and lost again without end.
- `release(scope)` stops. The rows stay until the next purge, which removes those that no remembered answer and no pending write needs. Kept again, the scope is downloaded again.
- `drop(scope)` stops, and deletes at once the rows of the scope and the remembered answers in it, also when the scope was never kept. A row that another kept scope has stays.

`release` is for a person who no longer wants the scope on this device. `drop` is for a person who lost the right to read it. After a `drop`, the pending writes still go to the server. One that is refused becomes a [Rejection](api.html#rejection-type) with its copy, and the row does not come back. A query of the scope that is still on the screen shows an empty list, so close its view.

When storage is full, the scope stays as it was, `partial` or `local`, and the `onError` of [persist](api.html#indexeddb-config-type) has the reason. The download starts again at the next connection, at the next start, or at the next `keep`.

```typescript
// Alice leaves a study group. The server says which decks she can still read,
// and the others leave the device now, not at the next purge.
const limit = (scopes: Scopes, readable: Signal<string[]>) =>
  observe(() => {
    Object.keys(scopes.kept)
      .filter((deck) => !readable.value.includes(deck))
      .forEach((deck) => scopes.drop(deck));
  });
```

```rescript
// Alice leaves a study group. The server says which decks she can still read,
// and the others leave the device now, not at the next purge.
let limit = (scopes: scopes, readable: Tilia.signal<array<string>>) =>
  Tilia.observe(() =>
    scopes.kept
    ->Dict.keysToArray
    ->Array.filter(deck => !(readable.value->Array.includes(deck)))
    ->Array.forEach(deck => scopes.drop(deck))
  )
```
