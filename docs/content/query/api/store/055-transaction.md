---
name: transaction
slug: transaction
kind: function
module: core
since: "0.3"
sort: 55
summary: Make several writes go together, in one push.
tags: []
signature.ts: "transaction: (fn: () => void) => void"
signature.res: "transaction: (unit => unit) => unit"
label: store.transaction(fn)
---

`transaction` belongs to the [Store](api.html#store-type) handle. The [upsert](api.html#upsert) and [remove](api.html#remove) calls made in `fn` go together: every view changes once, and the remote gets the writes in one `push`.

A read in `fn` sees the writes before it, lists too. `fn` can call any code of the app that writes. A transaction in a transaction is a part of it.

If `fn` throws, nothing is written: the rows are what they were, the remote hears nothing, and the caller gets the exception. A row edited in place keeps that edit, so give `upsert` a copy.

`fn` does not wait. Await what it needs before: a function that returns a promise does not compile.

The store sends one write at a time for each row. When the remote has not answered an older write of one of the rows, the whole transaction waits for that answer, and so does what is written after it.

The remote answers each write alone, and a write that it refuses does not take the others back. A remote that wants all or nothing refuses them all. [Store.make](api.html#store-make) sends its operations one at a time, so a backend that must get the writes in one request needs [Store.custom](api.html#store-custom).

```typescript
// Alice has the same card two times. One keeps the count of both, and the
// other goes. No list shows a moment between, and the server never gets only
// one half.
const join = (card: Card, double: Card) =>
  store.transaction(() => {
    store.upsert({ ...card, seen: card.seen + double.seen });
    store.remove(double.id);
  });
```

```rescript
// Alice has the same card two times. One keeps the count of both, and the
// other goes. No list shows a moment between, and the server never gets only
// one half.
let join = (card, double) =>
  store.transaction(() => {
    store.upsert({...card, seen: card.seen + double.seen})
    store.remove(double.id)
  })
```
