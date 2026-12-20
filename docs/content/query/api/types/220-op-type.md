---
name: Op
slug: op-type
kind: type
module: core
since: "0.1"
sort: 220
summary: Describe one unconfirmed outbox operation.
tags: []
signature.ts: |-
  type Op<T> =
    | { op: "upsert", value: T, base?: T }
    | { op: "remove", id: string, base?: T }
signature.res: |-
  @tag("op")
  type op<'a> =
    | @as("upsert") Upsert({value: 'a, base?: 'a})
    | @as("remove") Remove({id: string, base?: 'a})
label: Op
---

`Op` is one optimistic write not yet confirmed by the remote. `upsert` carries the full value; `remove` carries its id.

`base` is the row that the write started from. A remote reads in it the revision that the person edited, and compares it with `value` to find the members that changed or were cleared.

- An update has the row that the person edited. A remove has the row that the person removed. When the remote said a newer row since, through a conflict, a refresh or a delivery, `base` is that one.
- An edit made while another write of the row was out has the row that the remote saved.
- A create has no `base`: the store knew no row with this id.
- A row edited in place is its own base, so it shows no change. Give [upsert](api.html#upsert) a copy.

[Remote.push](api.html#remote-type) receives operations as an ordered batch. Confirm them through the matching [WriteChannel](api.html#write-channel-type) method.

```typescript
// A push translates each operation to the backend's verb. The backend gets the
// version that the person edited, and answers 409 if it holds a newer one.
const send = (op: Op<Card>) => {
  const version = op.base?.version;
  return op.op === "upsert"
    ? api.put(`/cards/${op.value.id}`, { card: op.value, version })
    : api.delete(`/cards/${op.id}`, { version });
};
```

```rescript
// A push translates each operation to the backend's verb. The backend gets the
// version that the person edited, and answers 409 if it holds a newer one.
let version = (base: option<card>) => base->Option.flatMap(card => card.version)
let send = op =>
  switch op {
  | Upsert({value, ?base}) =>
    Api.put(`/cards/${value.id}`, {card: value, version: ?version(base)})->Promise.thenResolve(_ => ())
  | Remove({id, ?base}) =>
    Api.delete(`/cards/${id}`, {version: ?version(base)})->Promise.thenResolve(_ => ())
  }
```
