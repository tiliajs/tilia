/**
 * One store for every page of an app, in a `SharedWorker`: one outbox, one
 * sync, and one hand on local storage, however many tabs are open. It is for
 * an app built as a PWA; another keeps its store in the page.
 *
 * The app writes its configuration once and two files import it. The worker
 * gives it to `serve`; the page gives it to `make` with `shared` as the
 * store. `query` and `store` are then what they are without a worker.
 */
type port = {
  postMessage: string => unit,
  mutable onmessage: {"data": string} => unit,
  close: unit => unit,
}

/** A `SharedWorker`, as far as a page needs one. */
type worker = {port: port}

/**
 * Run the store in this worker, for every page that connects. Call it while
 * the script of the worker runs, or the first page is missed.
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
let serve: (
  TiliaQuery.config<'query, 'a, TiliaQueryStore.t<'a>>,
  ~name: string,
) => unit => unit

/**
 * The store of a page whose worker runs `serve`. A write shows at once, and
 * is counted in `status.pending` from then on. If the browser stops the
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
let shared: (
  unit => worker,
  ~replaced: unit => unit=?,
) => TiliaQuery.store<'query, 'a, TiliaQueryStore.t<'a>>
