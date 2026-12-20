---
name: serve
slug: worker-serve
kind: function
module: core
since: "0.3"
sort: 410
summary: Run the store in a SharedWorker, for every tab.
tags: []
signature.ts: "function serve<T, Q>(config: Config<T, Q, Store<T>>, name: string): () => void"
signature.res: "TiliaQueryWorker.serve: (config<'query, 'a, Store.t<'a>>, ~name: string) => unit => unit"
label: serve(config, name)
---

TypeScript exports `serve` from `@tilia/query/worker`; ReScript exposes it as `TiliaQueryWorker.serve`. It runs in a `SharedWorker` of an app built as a PWA. With Vite, [tiliaQuery](api.html#vite-plugin) writes this file. It takes the [Config](api.html#config-type) that [make](api.html#make) takes, and answers every page that connects with [shared](api.html#worker-shared): one outbox and one sync, however many tabs are open.

It returns the heartbeat. Call it at least twice per refresh interval, in the worker: the [tick](api.html#tick) of a page does not reach it.

`name` says whose outbox this is. Give each store of one origin its own name, and keep it from one version of the app to the next. A new worker asks the one that has the name to stop, and starts to send when it has. After 5 seconds with no answer it takes the name.

```typescript
// sync.ts: the whole worker. `setup` is the configuration the page imports too.
import { serve } from "@tilia/query/worker";
import { setup } from "./setup";

setInterval(serve(setup, "flashcards"), 15_000);
```

```rescript
// Sync.res: the whole worker. `setup` is the configuration the page uses too.
setInterval(TiliaQueryWorker.serve(Setup.setup, ~name="flashcards"), 15_000)->ignore
```
