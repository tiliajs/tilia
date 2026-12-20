---
name: StoreChannels
slug: store-channels-type
kind: type
module: core
since: "0.1"
sort: 320
summary: Configure Store.custom with advanced channels and storage.
tags: []
signature.ts: |-
  type StoreChannels<T, Q> = {
    remote: Remote<T, Q>,
    persist?: Kv,
    lookup?: (query: Q, channel: LocalChannel<T>) => void,
    merge?: (change: Change<T>, remote: T) => boolean,
    expiry?: StoreExpiry,
    scopes?: ScopeConfig<T, Q>
  }
signature.res: |-
  type Store.channels<'query, 'a> = {
    remote: remote<'query, 'a>,
    persist?: Store.Kv.t,
    lookup?: ('query, Channel.local<'a>) => unit,
    merge?: (~change: change<'a>, ~remote: 'a) => bool,
    expiry?: Store.expiry,
    scopes?: Store.scopeConfig<'query, 'a>,
  }
label: StoreChannels
---

`StoreChannels` configures [Store.custom](api.html#store-custom):

- `remote` supplies low-level fetch and push channels.
- `persist` is the string keyspace; omission uses [Store.memory](api.html#store-memory).
- `lookup` may answer an unregistered query from a custom index as `partial` or certified `local`.
- `merge` reconciles remote values with local state in place and returns whether it succeeded. It defaults to [Store.byMember](api.html#store-by-member).
- `expiry` controls how long unheld query records remain in local retention.
- `scopes` says what a person can keep whole on a device. See [ScopeConfig](api.html#scope-config-type).

```typescript
// `Store.custom` with everything the shipped store offers around a remote:
// durable rows, an index for decks it has no record of, a merge that keeps
// both sides' edits, and a shorter memory than the default month.
const channels: StoreChannels<Card, DeckQuery> = {
  remote,
  persist: indexeddb({ name: "flashcards" }),
  lookup,
  merge,
  expiry: { local: 7 * 24 * 60 * 60_000 },
};
```

```rescript
// `Store.custom` with everything the shipped store offers around a remote:
// durable rows, an index for decks it has no record of, a merge that keeps
// both sides' edits, and a shorter memory than the default month.
let channels: Store.channels<deckQuery, card> = {
  remote,
  persist: TiliaQueryIndexedDb.make({name: "flashcards"}),
  lookup,
  merge,
  expiry: {local: 604_800_000.},
}
```
