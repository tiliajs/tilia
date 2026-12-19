// A server for the demo, inside Vite: a few cards in memory, and a version on
// each. `GET /api/log` lists the writes it received.
import type { IncomingMessage, ServerResponse } from "node:http";
import type { Connect, Plugin } from "vite";
import type { Card } from "./src/setup.ts";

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
  const answer = (response: ServerResponse, status: number, value?: unknown) => {
    response.statusCode = status;
    response.setHeader("content-type", "application/json");
    response.end(JSON.stringify(value ?? null));
  };
  return async (request, response, next) => {
    const path = request.url ?? "";
    if (path === "/api/log") return answer(response, 200, log);
    if (path === "/api/cards") return answer(response, 200, [...cards.values()]);
    if (!path.startsWith("/api/cards/")) return next();
    const id = decodeURIComponent(path.slice("/api/cards/".length));
    if (request.method === "DELETE") {
      log.push(`DELETE ${id}`);
      cards.delete(id);
      return answer(response, 200);
    }
    const card = await body(request);
    const held = cards.get(id);
    log.push(`PUT ${id} seen ${card.seen}`);
    if (held && held.version !== card.version) return answer(response, 409, held);
    const saved = { ...card, version: (held?.version ?? 0) + 1 };
    cards.set(id, saved);
    return answer(response, 200, saved);
  };
};

export const server = (): Plugin => ({
  name: "cards-server",
  configureServer: ({ middlewares }) => void middlewares.use(handler()),
  configurePreviewServer: ({ middlewares }) => void middlewares.use(handler()),
});
