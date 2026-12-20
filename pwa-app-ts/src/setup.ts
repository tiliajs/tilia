// What the page and the worker share. It must not touch the page: a worker has
// no document and no localStorage.
import { Store, type Config, type ScopeConfig } from "@tilia/query";
import { make as indexedDb } from "@tilia/query/indexeddb";

export type Card = { id: string; front: string; seen: number; version?: number };
export type All = Record<string, never>;
export type Batch = { whole: boolean; cards: Card[]; left: string[]; stamp: string };

const send = (method: string, id: string, card?: Card) =>
  fetch(`/api/cards/${id}`, { method, body: JSON.stringify(card) });

// One scope, so one connection. An app with many gives them all the same one.
const follow: ScopeConfig<Card, All>["follow"] = (_scope, stamp, channel) => {
  const feed = new EventSource(`/api/follow?${new URLSearchParams({ stamp: stamp ?? "" })}`);
  feed.onmessage = ({ data }) => {
    const { whole, cards, left, stamp }: Batch = JSON.parse(data);
    if (whole) channel.whole(cards, stamp);
    else channel.changes(cards, left, stamp);
  };
  feed.addEventListener("live", channel.live);
  feed.onerror = channel.end;
  channel.finally(() => feed.close());
};

export const setup: Config<Card, All, Store<Card>> = {
  id: (card) => card.id,
  matches: () => true,
  store: Store.make<Card, All>({
    find: (_query, answer) =>
      void fetch("/api/cards")
        .then((response) => response.json())
        .then(answer.fresh, (error: Error) => answer.fail(error.message)),
    upsert: (card, reply) =>
      void send("PUT", card.id, card).then(
        async (response) => {
          if (response.ok) reply({ outcome: "saved", value: await response.json() });
          else if (response.status === 409)
            reply({ outcome: "conflict", value: await response.json() });
          else reply("transient");
        },
        () => reply("transient"),
      ),
    remove: (id, reply) =>
      void send("DELETE", id).then(
        (response) => reply(response.ok ? "removed" : "transient"),
        () => reply("transient"),
      ),
    persist: indexedDb({ name: "cards" }),
    // The server counts the versions.
    merge: Store.byMember<Card>({ ignore: ["version"] }),
    scopes: { scope: () => "cards", follow },
  }),
};
