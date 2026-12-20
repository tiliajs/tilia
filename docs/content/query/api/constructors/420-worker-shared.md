---
name: shared
slug: worker-shared
kind: function
module: core
since: "0.3"
sort: 420
summary: Use the store of a SharedWorker in a page.
tags: []
signature.ts: "function shared<T, Q>(start: () => { port: object }, replaced?: () => void): StoreFactory<T, Q, Store<T>>"
signature.res: "TiliaQueryWorker.shared: (unit => worker, ~replaced: unit => unit=?) => store<'query, 'a, Store.t<'a>>"
label: shared(start, replaced)
---

TypeScript exports `shared` from `@tilia/query/worker`; ReScript exposes it as `TiliaQueryWorker.shared`. It is the [StoreFactory](api.html#store-factory-type) of a page whose worker runs [serve](api.html#worker-serve). The [Store](api.html#store-type) it gives is the same as without a worker, and has [scopes](api.html#scopes). They are there even when the configuration has no `scopes`, because a page cannot see it: the worker then keeps nothing, and says so in its console.

A write shows at once in its page, and in the others when the worker has it. `status.pending` counts it from the start. If the browser stops the worker, the next [tick](api.html#tick) of the page starts another, and sends again what the first had not taken.

Two pages that edit one row before they see each other are merged member by member. On the same member, the later write wins.

`replaced` is called when a new version of the app has taken the outbox. The page shows its last rows and its writes still go out, but it must reload to read again.

The URL of the worker must change when its code changes, or a new page can reach an old worker. Vite puts a hash in it.

```typescript
// Alice has the deck open in two tabs. Both show a card she passes in one, and
// the server hears of it once.
const worker = () =>
  new SharedWorker(new URL("./sync.ts", import.meta.url), { type: "module" });

const [cards, store] = make({ ...setup, store: shared(worker, askToReload) });
```

```rescript
// Alice has the deck open in two tabs. Both show a card she passes in one, and
// the server hears of it once. `startSync` binds `new SharedWorker(...)`.
let (cards, store) = TiliaQuery.make({
  ...Setup.setup,
  store: TiliaQueryWorker.shared(startSync, ~replaced=askToReload),
})
```
