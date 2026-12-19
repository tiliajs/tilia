// TypeScript surface of `@tilia/query/vite`, on top of src/vite.js — keep in
// sync with it.

export type Options = {
  /** The file that exports `setup`, the configuration that `make` takes. The
   * worker imports it too, so it uses no `document` and no `localStorage`. */
  setup: string;
  /** Names the outbox. One for each store of the origin, and the same in every
   * version of the app. */
  name: string;
  /** Make a PWA. Default: `false`, and then nothing is generated. */
  pwa?: boolean;
  /** The web app manifest. `start_url`, `scope` and `display` have defaults.
   * Without it, the app brings its own. */
  manifest?: Record<string, unknown>;
};

/**
 * Give the app its `setup` through `virtual:tilia-query`, and make a PWA of it
 * when `pwa` is true: one store for every tab in a `SharedWorker`, a service
 * worker that keeps the files of the build, and a manifest.
 *
 * When a new version of the app has taken over, an old page gets a
 * `tilia-query:replaced` event on `window`, and must reload to read again.
 */
export function tiliaQuery(options: Options): { name: string };
