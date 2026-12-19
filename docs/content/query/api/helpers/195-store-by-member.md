---
name: Store.byMember
slug: store-by-member
kind: function
module: core
since: "0.3"
sort: 195
summary: Merge a remote row into a local one, member by member.
tags: []
signature.ts: "Store.byMember<T>(config: { ignore?: (keyof T & string)[] }): (change: Change<T>, remote: T) => boolean"
signature.res: "Store.byMember: Store.byMember => (~change: change<'a>, ~remote: 'a) => bool"
label: Store.byMember(config)
---

`Store.byMember` returns the three-way merge that [Store.make](api.html#store-make) and [Store.custom](api.html#store-custom) use when `merge` is omitted. Call it to name the members the backend owns.

For an `updated` [Change](api.html#change-type), it compares each member of the row:

- A member the person did not edit takes the remote value.
- An edit stands while the remote did not change the same member.
- A member changed on both sides to different values is a conflict. One is enough: the remote row wins whole, and the conflict is recorded with the `base`, `edited` and `remote` rows.

A `clean` row is replaced by the remote one. A pending create or remove stands.

Members in `ignore` always take the remote value and never conflict. A nested object is one value, compared as JSON. A member missing from the written row counts as removed, so list in `ignore` what the app does not write.

```typescript
// Nora corrects `back` on her phone while Alice, offline, passes the card.
// Both edits stay. `version` is the server's: a write always goes again with
// the one the server holds now.
const merge = Store.byMember<Card>({ ignore: ["version"] });
```

```rescript
// Nora corrects `back` on her phone while Alice, offline, passes the card.
// Both edits stay. `version` is the server's: a write always goes again with
// the one the server holds now.
let merge = Store.byMember({ignore: ["version"]})
```
