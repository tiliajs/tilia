# pwa-app-ts

A small PWA with [`@tilia/query`](../query/README.md): a list of cards that
opens with no network, and one store for every tab. The guide is
[query/docs/pwa.md](../query/docs/pwa.md).

```sh
pnpm build:pwa && pnpm preview   # the PWA
pnpm build && pnpm preview       # the same app, with no worker
```

The server is in `server.ts`, inside Vite. It keeps the cards in memory, and
`/api/log` lists the writes it received.

Open the PWA in two tabs:

- Press **Seen** in one. Both change, and `/api/log` has one write.
- Stop the server and reload. The cards are there, and a write waits.
- Start the server again. The write goes, one time.
- Check **Keep on this device**. The server then sends each change: press **Seen**
  in another browser, and the card changes here at once. The normal build has no
  such switch, because its store runs in the page.

| File | What it does |
| --- | --- |
| `vite.config.ts` | The switch |
| `src/setup.ts` | The configuration that the page and the worker share, and the `follow` of the kept cards |
| `src/main.ts` | The page |
