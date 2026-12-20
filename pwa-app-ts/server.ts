// A server for the demo, inside Vite: a few cards in memory, and a version on
// each. `GET /api/log` lists the writes it received, and `GET /api/follow` sends
// each change to the devices that keep the cards.
import { randomUUID } from "node:crypto";
import type { IncomingMessage, ServerResponse } from "node:http";
import type { Connect, Plugin } from "vite";
import type { Batch, Card } from "./src/setup.ts";

const body = async (request: IncomingMessage) => {
  let text = "";
  for await (const chunk of request) text += chunk;
  return JSON.parse(text) as Card;
};

const handler = (): Connect.NextHandleFunction => {
  const cards = new Map<string, Card>(
    ["cat", "dog"].map((front) => [front, { id: front, front, seen: 0, version: 1 }]),
  );
  const log: string[] = [];
  // A stamp is the run of the server and the number of its last change. After a
  // restart no stamp is known, and a device gets every card again.
  const run = randomUUID();
  const changed = new Map<string, number>();
  const followers = new Set<ServerResponse>();
  let last = 0;
  const batch = (since: number): Batch => {
    const ids = [...changed].filter(([, at]) => at > since).map(([id]) => id);
    return {
      whole: false,
      cards: ids.flatMap((id) => cards.get(id) ?? []),
      left: ids.filter((id) => !cards.has(id)),
      stamp: `${run} ${last}`,
    };
  };
  const send = (response: ServerResponse, value: Batch) =>
    response.write(`data: ${JSON.stringify(value)}\n\n`);
  const change = (id: string) => {
    changed.set(id, ++last);
    followers.forEach((follower) => send(follower, batch(last - 1)));
  };
  const follow = (response: ServerResponse, stamp: string) => {
    response.writeHead(200, { "content-type": "text/event-stream" });
    const [known, since] = stamp.split(" ");
    if (known !== run) send(response, { ...batch(last), whole: true, cards: [...cards.values()] });
    else if (Number(since) < last) send(response, batch(Number(since)));
    response.write("event: live\ndata:\n\n");
    followers.add(response);
    response.on("close", () => followers.delete(response));
  };
  const answer = (response: ServerResponse, status: number, value?: unknown) => {
    response.statusCode = status;
    response.setHeader("content-type", "application/json");
    response.end(JSON.stringify(value ?? null));
  };
  return async (request, response, next) => {
    const path = request.url ?? "";
    if (path === "/api/log") return answer(response, 200, log);
    if (path === "/api/cards") return answer(response, 200, [...cards.values()]);
    if (path.startsWith("/api/follow?"))
      return follow(response, new URLSearchParams(path.split("?")[1]).get("stamp") ?? "");
    if (!path.startsWith("/api/cards/")) return next();
    const id = decodeURIComponent(path.slice("/api/cards/".length));
    if (request.method === "DELETE") {
      log.push(`DELETE ${id}`);
      if (cards.delete(id)) change(id);
      return answer(response, 200);
    }
    const card = await body(request);
    const held = cards.get(id);
    log.push(`PUT ${id} seen ${card.seen}`);
    if (held && held.version !== card.version) return answer(response, 409, held);
    const saved = { ...card, version: (held?.version ?? 0) + 1 };
    cards.set(id, saved);
    change(id);
    return answer(response, 200, saved);
  };
};

export const server = (): Plugin => ({
  name: "cards-server",
  configureServer: ({ middlewares }) => void middlewares.use(handler()),
  configurePreviewServer: ({ middlewares }) => void middlewares.use(handler()),
});
