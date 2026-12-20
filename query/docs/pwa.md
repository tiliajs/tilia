# Make a PWA

A PWA opens with no network and shows what the device holds. With Vite, it is
one switch:

```typescript
// vite.config.ts
import { tiliaQuery } from "@tilia/query/vite";

export default defineConfig(({ mode }) => ({
  plugins: [
    tiliaQuery({
      setup: "./src/setup.ts",
      name: "cards",
      pwa: mode === "pwa",
      manifest: { name: "Cards", icons: [{ src: "icon.svg", sizes: "any" }] },
    }),
  ],
}));
```

With `pwa: true`, the build gets:

- a **shared worker** that runs the store: one outbox and one sync for every
  open tab;
- a **service worker**, `sw.js`, that keeps the files of the app;
- the **manifest**, and its link in `index.html`.

With `pwa: false` it gets none of them, and the store runs in the page.
[pwa-app-ts](../../pwa-app-ts) is a small app made this way.

## The app

The configuration has its own file, because the worker imports it too. A worker
has no `document` and no `localStorage`, so this file uses neither.

```typescript
// src/setup.ts
export const setup: Config<Card, DeckQuery, Store<Card>> = {
  id: (card) => card.id,
  matches: (query, card) => card.deck === query.deck,
  store: Store.make<Card, DeckQuery>({
    find,
    upsert,
    remove,
    persist: indexedDb({ name: "cards" }),
  }),
};
```

The page takes it from the plugin, which puts the right store in it:

```typescript
import { setup } from "virtual:tilia-query";

const [query, store] = make({ ...setup, sort });
setInterval(query.tick, 15_000);
```

The page keeps its `tick`. It is also how it finds out that the browser stopped
the worker, and starts another.

TypeScript reads the type from your file, with one line in `tsconfig.json`:

```json
"paths": { "virtual:tilia-query": ["./src/setup.ts"] }
```

In ReScript, bind it:

```rescript
@module("virtual:tilia-query")
external setup: TiliaQuery.config<deckQuery, card, TiliaQuery.Store.t<card>> = "setup"
```

## Options

- `setup`: the file above.
- `name`: names the outbox. Give each store of one origin its own name, and keep
  it from one version of the app to the next.
- `pwa`: the switch. Default: `false`.
- `manifest`: the web app manifest. `start_url`, `scope` and `display` have
  defaults. Leave it out if the app brings its own.

`vite --mode pwa` also runs the shared worker, but no service worker: it would
hide your changes.

## A new version of the app

The app opens from the files it keeps, and gets the new ones meanwhile. The next
opening, or a reload, shows the new version. Its worker waits until the old one has
stopped, 5 seconds at most, and takes the outbox. Each old tab gets an event:

```typescript
addEventListener("tilia-query:replaced", showReload);
```

The old tab still shows its last rows, and what it writes goes to the new
worker, but it reads nothing new until it reloads. Ask the person, or wait until
they finish what they write.

## The session

The worker cannot read a token that the page holds in memory. A cookie needs
nothing. For another kind of session, the page sends it, for example with a
`BroadcastChannel` that `setup.ts` listens to.

## Keep a deck on the device

A PWA remembers the answers to the queries it was asked. With `scopes` in the
store, a person can keep a whole part of the data, such as a deck, and the app
then answers any query in it with no network:

```typescript
// src/setup.ts, in Store.make
scopes: {
  // The scope that a query asks in.
  scope: (query) => query.deck,
  // Send what changed since `stamp`, then each change.
  follow: (deck, stamp, channel) => {
    const feed = server.follow(deck, stamp);
    feed.onWhole(({ cards, stamp }) => channel.whole(cards, stamp));
    feed.onChanges(({ cards, left, stamp }) => channel.changes(cards, left, stamp));
    feed.onLive(channel.live);
    feed.onRefused(channel.lost);
    feed.onClose(channel.end);
    channel.finally(feed.close);
  },
},
```

```typescript
// The page. `scopes` is absent when the store runs in the page.
store.scopes?.keep("spanish");
store.scopes?.kept.spanish; // "partial", then "local" or "fresh"
store.scopes?.release("spanish");
```

Give all the follows one connection. A card that moves between two kept decks is
in the messages of both, and over two connections the older one can arrive last.
The page imports `setup.ts` too, so open the connection in `follow`, not when the
file loads.

`pwa-app-ts` has a small `follow` and its server. The rules of each call are in the
[reference](https://tiliajs.dev/query/api.html#scope-config-type).

## What the server pushes

`store.receive` of a page reaches the worker, but every tab would pass on the same
message. To listen one time, take the store where it is made, in the worker:

```typescript
// src/setup.ts
const cards = Store.make<Card, DeckQuery>({ find, upsert, remove, persist, scopes });

store: (schema, binding) => {
  const [source, store] = cards(schema, binding);
  server.onPush(store.receive.changed);
  return [source, store];
},
```

`store.scopes` is absent here. It is for the page.

## Sign out

`await store.clear()` empties the store for every tab. Before it, the worker must
forget the session: an open view asks again at once, and the rows come back if the
session still works. Then leave the page. The
[reference](https://tiliajs.dev/query/api.html#clear) has the whole order.

## What to know

- `sw.js` keeps scripts, styles, pages, images and fonts. Sound and video come
  from the network.
- An address that is not a file of the build comes from the network. Without
  it, `index.html` answers.
- A write is in the memory of its page until the worker answers, which takes a
  few milliseconds. `status.pending` counts it from the start.
- Two tabs that edit one card before they see each other are merged member by
  member. On the same member, the later write wins.
- `SharedWorker` is in Chrome, Edge, Firefox and Safari, and in Chrome on
  Android from version 148. Elsewhere the store runs in the page.

## Without Vite

`@tilia/query/worker` is what the plugin uses. The worker calls `serve`, and the
page gives `shared` to `make`:

```typescript
// sync.ts
setInterval(serve(setup, "cards"), 15_000);
```

```typescript
const worker = () =>
  new SharedWorker(new URL("./sync.ts", import.meta.url), { type: "module" });

const [query, store] = make({ ...setup, store: shared(worker, showReload) });
```

The URL of the worker must change when its code changes, or a new page can reach
an old worker. Vite puts a hash in it.

The service worker and the manifest are then yours to write.
