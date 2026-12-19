---
name: Rejection
slug: rejection-type
kind: type
module: core
since: "0.1"
sort: 230
summary: Preserve context for a reverted optimistic operation.
tags: []
signature.ts: |-
  type Rejection<T> =
    | { rejection: "createConflict", edited: T, remote?: T }
    | { rejection: "createFailed", edited: T, message: string, kind: RejectionKind }
    | { rejection: "updateConflict", base: T, edited: T, remote?: T }
    | { rejection: "updateFailed", base: T, edited: T, message: string, kind: RejectionKind }
    | { rejection: "removeConflict", base: T, remote?: T }
    | { rejection: "removeFailed", base: T, message: string, kind: RejectionKind }

  type RejectionKind = "refused" | "invalid"
signature.res: |-
  @tag("rejection")
  type rejection<'a> =
    | @as("createConflict") CreateConflict({edited: 'a, remote?: 'a})
    | @as("createFailed") CreateFailed({edited: 'a, message: string, kind: kind})
    | @as("updateConflict") UpdateConflict({base: 'a, edited: 'a, remote?: 'a})
    | @as("updateFailed") UpdateFailed({base: 'a, edited: 'a, message: string, kind: kind})
    | @as("removeConflict") RemoveConflict({base: 'a, remote?: 'a})
    | @as("removeFailed") RemoveFailed({base: 'a, message: string, kind: kind})

  type kind =
    | @as("refused") Refused
    | @as("invalid") Invalid
label: Rejection
---

`Rejection` records an optimistic create, update, or remove that was reverted. Conflict variants come from a remote value that `merge` could not reconcile, including one supplied through `WriteChannel.conflict`. Failed variants come from `WriteChannel.reject` or `fail` and carry the remote message and a `kind`:

- `refused` is the rules saying no. The same write may pass once they change, so [retry](api.html#retry) sends it again. This is the default.
- `invalid` is a fault in what the client sent. It fails each time, so `retry` keeps the record and sends nothing; only [discard](api.html#discard) settles it.

A rejection stored by 0.1, before kinds existed, is restored as `refused`.

`edited` is the latest local edit. `base` is the value it started from, or the removed value. `remote` is the row a conflict met, so a screen can show the three versions. It is absent when the remote deleted the row, and on a record stored before 0.3. These fields are JSON-copied snapshots; the current remote value already stands in the store.

At most one rejection exists per id. A later write clears it. [retry](api.html#retry) queues its work again; [discard](api.html#discard) drops only the record.

```typescript
// One line per refused write, in outbox order: retry the first and the ones
// it caused may follow. Conflicts have no message of their own; failures
// carry the server's.
const describe = (rejection: Rejection<Card>) => {
  switch (rejection.rejection) {
    case "createConflict": return `"${rejection.edited.front}" already exists on the server`;
    case "updateConflict": return `"${rejection.edited.front}" changed on the server while you edited it`;
    case "removeConflict": return `"${rejection.base.front}" changed on the server before it was removed`;
    case "removeFailed": return `"${rejection.base.front}": ${rejection.message}`;
    default: return `"${rejection.edited.front}": ${rejection.message}`;
  }
};
```

```rescript
// One line per refused write, in outbox order: retry the first and the ones
// it caused may follow. Conflicts have no message of their own; failures
// carry the server's.
let describe = rejection =>
  switch rejection {
  | CreateConflict({edited}) => `"${edited.front}" already exists on the server`
  | UpdateConflict({edited}) => `"${edited.front}" changed on the server while you edited it`
  | RemoveConflict({base}) => `"${base.front}" changed on the server before it was removed`
  | CreateFailed({edited, message}) | UpdateFailed({edited, message}) => `"${edited.front}": ${message}`
  | RemoveFailed({base, message}) => `"${base.front}": ${message}`
  }
```
