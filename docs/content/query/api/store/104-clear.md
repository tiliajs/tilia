---
name: clear
slug: clear
kind: function
module: core
since: "0.3"
sort: 104
summary: Delete everything the store holds.
tags: []
signature.ts: "clear: () => Promise<void>"
signature.res: "clear: unit => promise<unit>"
label: store.clear()
---

`clear` deletes the rows, the remembered answers, the kept [scopes](api.html#scopes), the rejections, and the writes that wait. It is for a person who signs out. A session that only expired needs no `clear`: the writes go out after the next sign-in.

The writes that wait are lost. Read `pending` in [status](api.html#status) and warn the person first.

The promise resolves when storage is empty. It rejects when storage cannot prove it, for example because the browser closed the database: the old rows and writes can then come back, in a view that is still open or after a restart. Call `clear` again. If it rejects again, do not open another session on this device. Ask the person to delete the data of the site and to close its tabs.

A view that is still open asks its query again, and the rows come back if the session still works. So a sign-out has an order, with or without a network:

- The tab that signs out removes the token from the storage that the tabs share, and from the worker. Wait until the worker says that it forgot. No tab keeps a copy in memory, or its open views ask with it.
- `clear` runs to its end. A page that leaves before can keep every row on the device.
- The page leaves, so no view is open.
- The server hears of it later, when there is a network.

Each other open tab then calls `clear` and leaves too. A tab that was frozen can hear of the sign-out after the next person signed in, and its `clear` would delete the rows of that person: when the shared storage has a session again, it only leaves.

In an app built as a PWA, one `clear` empties the store of all the tabs, but an open view can still ask again. A tab that a new version [replaced](api.html#worker-shared) reloads before it signs out: its `clear` waits for the worker of the new version, and that one runs only while a new tab is open. Without a worker, each tab has a store of its own, and a tab that does not clear it writes its rows back.

```typescript
// Alice signs out in a tunnel. `forget` drops the token of the tabs and of the
// worker, and tells the server at the next connection. If `clear` rejects two
// times, the sign-in page does not open.
const leave = async () => {
  await store.clear().catch(() => store.clear());
  location.assign("/sign-in");
};

const tabs = new BroadcastChannel("sign-out");
tabs.onmessage = () => (localStorage.getItem("session") ? location.assign("/") : leave());

const signOut = async () => {
  const { pending } = store.status;
  if (pending > 0 && !(await ask(`${pending} changes are not on the server. Lose them?`))) return;
  await session.forget();
  tabs.postMessage("leave");
  await leave();
};
```

```rescript
// Alice signs out in a tunnel. `forget` drops the token of the tabs and of the
// worker, and tells the server at the next connection. If `clear` rejects two
// times, the sign-in page does not open.
let leave = async () => {
  try await store.clear() catch {
  | _ => await store.clear()
  }
  Location.assign("/sign-in")
}

let tabs = BroadcastChannel.make("sign-out")
tabs->BroadcastChannel.onMessage(async () =>
  switch LocalStorage.getItem("session") {
  | Some(_) => Location.assign("/")
  | None => await leave()
  }
)

let signOut = async () => {
  let {pending} = store.status
  if pending === 0 || (await ask(`${pending->Int.toString} changes are not on the server. Lose them?`)) {
    await Session.forget()
    tabs->BroadcastChannel.postMessage("leave")
    await leave()
  }
}
```
