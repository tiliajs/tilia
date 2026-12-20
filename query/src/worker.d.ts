// TypeScript surface of `@tilia/query/worker`, on top of
// src/TiliaQueryWorker.res — keep in sync with it.
import type { Config, Store, StoreFactory } from "./index";

/**
 * Run the store in this `SharedWorker`, for every page that connects: one
 * outbox, one sync, and one hand on local storage, however many tabs are
 * open. Call it while the script of the worker runs, or the first page is
 * missed.
 *
 * Answers with the heartbeat. The worker owns no timer, like the engine, and
 * the ticks of the pages do not reach it: call it at least twice per refresh
 * interval.
 *
 * `name` says whose outbox this is. Give each store of one origin its own,
 * and the same one in every version of the app: a worker takes the name from
 * the one that has it, so a new version starts to send when the old one
 * stops.
 */
export function serve<T, Q>(config: Config<T, Q, Store<T>>, name: string): () => void;

/**
 * The store of a page whose worker runs {@link serve}. A write shows at once,
 * and is counted in `status.pending` from then on. If the browser stops the
 * worker, the next heartbeat starts another, and what the first had not taken
 * is sent again.
 *
 * Two pages that edit one row before they see each other are merged member by
 * member; on the same member, the later write wins.
 *
 * `scopes` is always there, because a page cannot see the configuration of the
 * worker. When that one has no `scopes`, the worker says so in its console and
 * keeps nothing. `clear` empties the store of every page, and what a page made
 * before it heard of it is lost.
 *
 * `replaced` is called when a new version of the app has taken over. This
 * page then shows what it last had. Its writes still go to the new worker,
 * but it must reload to read again: ask the person, or wait for a good
 * moment.
 */
export function shared<T, Q>(
  start: () => { port: object },
  replaced?: () => void,
): StoreFactory<T, Q, Store<T>>;
