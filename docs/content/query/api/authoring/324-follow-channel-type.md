---
name: FollowChannel
slug: follow-channel-type
kind: type
module: core
since: "0.3"
sort: 324
summary: Send a kept scope and its changes.
tags: []
signature.ts: |-
  type FollowChannel<T> = {
    whole: (rows: T[], stamp: string) => void,
    changes: (rows: T[], removed: string[], stamp: string) => void,
    live: () => void,
    fail: (message: string) => void,
    end: () => void,
    lost: () => void,
    finally: (teardown: () => void) => void
  }
signature.res: |-
  type Channel.follow<'a> = {
    whole: (array<'a>, ~stamp: string) => unit,
    changes: (array<'a>, ~removed: array<string>, ~stamp: string) => unit,
    live: unit => unit,
    fail: string => unit,
    end: unit => unit,
    lost: unit => unit,
    finally: (unit => unit) => unit,
  }
label: FollowChannel
---

`FollowChannel` is passed to the `follow` of [ScopeConfig](api.html#scope-config-type). A stamp is text that only the backend reads, such as a revision. The store keeps the last one with the rows, and gives it back when it follows the scope again.

- `whole(rows, stamp)` sends every row of the scope as of `stamp`. A row that is not listed left the scope. Use it when there is no stamp, or when the backend no longer has the changes since the stamp it got.
- `changes(rows, removed, stamp)` sends what changed since the stamp before, also what this device wrote. `removed` lists the ids that left the scope. The device deletes such a row, unless another kept scope has it or an open query outside the kept scopes shows it.
- `live()` says that the device has all changes up to now, and that each new one will follow. The queries in the scope then claim `fresh`. Before it, they claim `local`. When nothing changed since the stamp, it is the only call. With no stamp stored, it claims nothing.
- `fail(message)` reports a failure to the queries open in the scope. The follow stays open. With no query open in the scope, nobody hears it, so `follow` logs what it must not lose.
- `end()` closes the follow. Call it when the connection is lost: until then, the queries stay `fresh`. The store follows again at the next [tick](api.html#tick) online.
- `lost()` says that this device may not read the scope, or that the scope does not exist. The follow closes, and the store drops the scope as `drop` does in [Scopes](api.html#scopes-type). A session that ended is not a lost scope: call `end`.
- `finally(teardown)` registers cleanup run once when the follow closes, as in [ReadChannel](api.html#read-channel-type).

The scope is complete when its first stamp is stored, so the first call without a stamp is `whole`. If it is `changes`, the store closes the follow, reports a failure, and follows again only at the next connection, at the next start, or at the next `keep`.

```typescript
// `server` has one socket for all the kept decks, so a card that moves between
// two of them arrives in order. It compares the stamp with its own list of
// changes, and answers with the whole deck or with what is new. It refuses a
// deck that Alice cannot read, or that does not exist.
const follow = (deck: string, stamp: string | undefined, channel: FollowChannel<Card>) => {
  const feed = server.follow(deck, stamp);
  feed.onWhole(({ cards, stamp }) => channel.whole(cards, stamp));
  feed.onChanges(({ cards, left, stamp }) => channel.changes(cards, left, stamp));
  feed.onLive(channel.live);
  feed.onError((error) => channel.fail(error.message));
  feed.onRefused(channel.lost);
  feed.onClose(channel.end);
  channel.finally(feed.close);
};
```

```rescript
// `server` has one socket for all the kept decks, so a card that moves between
// two of them arrives in order. It compares the stamp with its own list of
// changes, and answers with the whole deck or with what is new. It refuses a
// deck that Alice cannot read, or that does not exist.
let follow = (deck, ~stamp, channel: Channel.follow<card>) => {
  let feed = server.follow(deck, stamp)
  feed.onWhole(({cards, stamp}) => channel.whole(cards, ~stamp))
  feed.onChanges(({cards, left, stamp}) => channel.changes(cards, ~removed=left, ~stamp))
  feed.onLive(channel.live)
  feed.onError(message => channel.fail(message))
  feed.onRefused(channel.lost)
  feed.onClose(channel.end)
  channel.finally(feed.close)
}
```
