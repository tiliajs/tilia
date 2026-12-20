---
name: ScopeConfig
slug: scope-config-type
kind: type
module: core
since: "0.3"
sort: 322
summary: Say what a device can keep whole, and how it arrives.
tags: []
signature.ts: |-
  type ScopeConfig<T, Q> = {
    scope: (query: Q) => string | undefined,
    follow: (scope: string, stamp: string | undefined, channel: FollowChannel<T>) => void
  }
signature.res: |-
  type Store.scopeConfig<'query, 'a> = {
    scope: 'query => option<string>,
    follow: (string, ~stamp: option<string>, Channel.follow<'a>) => unit,
  }
label: ScopeConfig
---

`ScopeConfig` is the `scopes` of [StoreConfig](api.html#store-config-type) and [StoreChannels](api.html#store-channels-type). A person then keeps a scope with [store.scopes](api.html#scopes).

- `scope(query)` names the scope that the query asks in. For a query that asks across scopes, it answers `undefined` / `None`, and the query is answered as without scopes. A query by id names no scope either. The first time it is asked, the store reads every row on the device to find it, and says `partial`. A `lookup` in [StoreConfig](api.html#store-config-type) can read the one row, by its id under [Store.rowTag](api.html#store-row-tag), and say `local`.
- `follow(scope, stamp, channel)` sends the rows of a kept scope, then each change, through a [FollowChannel](api.html#follow-channel-type). `stamp` is the last one that this device stored: send what changed since. With no stamp, the device has nothing: send the whole scope.

There is one follow for each kept scope, however many tabs are open. It opens at `keep` or at a [tick](api.html#tick), and only while `online` is true. Going offline does not close it: `follow` knows its connection, and calls `end`. While it is open and the scope is complete, a query in the scope does not call the backend's `find` or `fetch`. Like the rest of the configuration, `follow` runs in the worker, so it uses no `document`.

Give all the follows one connection, in the order of the server. A card that moves from one kept deck to another is in the messages of both. Over two connections, the older message can arrive last, and the card then stays old until it changes again.

`scope` is a promise: every row that matches the query is in the scope it names. The store answers from the scope alone. If a matching row is elsewhere, the answer says `local` and the row is missing.

The store finds a false `scope` in one case: the backend answered the query before the scope was complete. When the scope takes over, a row of that answer that is not in the scope is reported to the `onError` of [Config](api.html#config-type). To test `scope`, open the views first, then keep the scope. A query that is first asked after the download is not checked.

```typescript
// A deck is a scope. "The Spanish cards I never passed" asks in one deck.
// "All the cards I never passed" asks across decks, and names no scope.
type CardQuery = { deck?: string; seen?: number };

const scopes: ScopeConfig<Card, CardQuery> = {
  scope: (query) => query.deck,
  follow,
};
```

```rescript
// A deck is a scope. "The Spanish cards I never passed" asks in one deck.
// "All the cards I never passed" asks across decks, and names no scope.
type cardQuery = {deck?: string, seen?: int}

let scopes: Store.scopeConfig<cardQuery, card> = {
  scope: query => query.deck,
  follow,
}
```
