---
name: tiliaQuery
slug: vite-plugin
kind: function
module: core
since: "0.3"
sort: 405
summary: Make a PWA of the app with one switch in Vite.
tags: []
signature.ts: "function tiliaQuery(options: { setup: string; name: string; pwa?: boolean; manifest?: object }): Plugin"
signature.res: "// In vite.config: the plugin is JavaScript."
label: tiliaQuery(options)
---

`tiliaQuery`, from `@tilia/query/vite`, gives the page its configuration through `virtual:tilia-query`. With `pwa: true`, that configuration has its store in a worker that every tab shares, and the build gets a service worker that keeps the files of the app, and a manifest. With `pwa: false`, nothing is generated.

- `setup` is the file that exports `setup`, the [Config](api.html#config-type) of [make](api.html#make). The worker imports it too, so it uses no `document` and no `localStorage`.
- `name` says whose outbox this is. Give each store of one origin its own, and keep it from one version of the app to the next.
- `manifest` is the web app manifest. `start_url`, `scope` and `display` have defaults. Leave it out if the app brings its own.

When a new version has taken over, an old page gets a `tilia-query:replaced` event on `window`. It shows its last rows and its writes still go out, but it must reload to read again.

```typescript
// vite.config.ts. `vite build` makes a normal app, `--mode pwa` a PWA.
import { tiliaQuery } from "@tilia/query/vite";

export default defineConfig(({ mode }) => ({
  plugins: [
    tiliaQuery({ setup: "./src/setup.ts", name: "flashcards", pwa: mode === "pwa", manifest }),
  ],
}));

// The page: the same line for the two builds.
import { setup } from "virtual:tilia-query";
const [cards, store] = make(setup);
```

```rescript
// The page: the same line for the two builds.
@module("virtual:tilia-query")
external setup: TiliaQuery.config<deckQuery, card, TiliaQuery.Store.t<card>> = "setup"

let (cards, store) = TiliaQuery.make(setup)
```
