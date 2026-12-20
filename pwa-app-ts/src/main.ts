import { observe } from "tilia";
import { make } from "@tilia/query";
// `setup.ts`, with the store in a worker when the build makes a PWA.
import { setup } from "virtual:tilia-query";
import type { Card } from "./setup.ts";

const find = <T extends Element>(selector: string) => document.querySelector<T>(selector)!;

// Another tab runs a newer version. The person chooses the moment.
addEventListener("tilia-query:replaced", () => (find<HTMLElement>("#old").hidden = false));
find<HTMLButtonElement>("#old button").onclick = () => location.reload();

const [query, store] = make({
  ...setup,
  sort: () => (cards: Card[]) => cards.toSorted((a, b) => a.front.localeCompare(b.front)),
});

setInterval(query.tick, 15_000);

const row = (card: Card) => {
  const item = document.createElement("li");
  const name = document.createElement("span");
  const seen = document.createElement("button");
  const remove = document.createElement("button");
  name.textContent = card.front;
  seen.textContent = `Seen ${card.seen}`;
  seen.onclick = () => store.upsert({ ...card, seen: card.seen + 1 });
  remove.textContent = "Remove";
  remove.onclick = () => store.remove(card.id);
  item.append(name, seen, remove);
  return item;
};

observe(() => {
  const cards = query.array({});
  const loaded = typeof cards === "object" && cards.state === "loaded" ? cards : undefined;
  find("#cards").replaceChildren(...(loaded?.data.map(row) ?? []));
  find("#status").textContent = `${loaded?.claim ?? "no cards"}, ${store.status.pending} to send`;
});

// Absent when the store runs in the page: then there is no switch.
const { scopes } = store;
if (scopes) {
  const keep = find<HTMLInputElement>("#keep input");
  find<HTMLElement>("#keep").hidden = false;
  keep.onchange = () => (keep.checked ? scopes.keep("cards") : scopes.release("cards"));
  observe(() => {
    const claim = scopes.kept.cards;
    keep.checked = claim !== undefined;
    find("#keep span").textContent = claim === "partial" ? "Downloading" : "Keep on this device";
  });
}

find<HTMLFormElement>("#add").onsubmit = (event) => {
  event.preventDefault();
  const form = event.target as HTMLFormElement;
  const front = String(new FormData(form).get("front"));
  store.upsert({ id: crypto.randomUUID(), front, seen: 0 });
  form.reset();
};
