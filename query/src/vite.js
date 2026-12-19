// The Vite plugin: one switch that makes a PWA of an app on `@tilia/query`. It
// generates what such an app would otherwise copy: the file of the shared
// worker, the service worker and the manifest.
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join, relative, resolve, sep } from "node:path";
import { serviceWorker } from "./serviceWorker.js";

const virtual = "virtual:tilia-query";
const resolved = `\0${virtual}`;

// What an app needs to open. Sound and video load when they are asked for.
const kept = /\.(html|js|mjs|css|json|wasm|webmanifest|svg|png|ico|jpg|jpeg|webp|avif|woff2?)$/;

const posix = (path) => path.split(sep).join("/");

const files = (dir) =>
  readdirSync(dir, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => posix(relative(dir, join(entry.parentPath ?? entry.path, entry.name))))
    .filter((file) => kept.test(file) && file !== "sw.js")
    .sort();

const sync = (setup, name) => `import { serve } from "@tilia/query/worker";
import { setup } from ${JSON.stringify(setup)};
setInterval(serve(setup, ${JSON.stringify(name)}), 15000);
`;

const page = (setup, worker, registration) => `import { setup as own } from ${JSON.stringify(setup)};
import { shared } from "@tilia/query/worker";
import Sync from ${JSON.stringify(`${worker}?sharedworker`)};
${registration}
const replaced = () => dispatchEvent(new Event("tilia-query:replaced"));
export const setup = "SharedWorker" in globalThis
  ? { ...own, store: shared(() => new Sync(), replaced) }
  : own;
`;

const register = (base) =>
  `if ("serviceWorker" in navigator) navigator.serviceWorker.register(${JSON.stringify(`${base}sw.js`)});`;

export function tiliaQuery({ setup, name, pwa = false, manifest }) {
  let config;
  let own;
  let worker;
  const built = () => pwa && config.command === "build" && !config.build.ssr;

  return {
    name: "tilia-query",
    config: () =>
      pwa
        ? {
            worker: { format: "es" },
            optimizeDeps: { include: ["@tilia/query", "@tilia/query/worker"] },
          }
        : undefined,
    configResolved(from) {
      config = from;
      own = posix(resolve(config.root, setup));
      if (pwa) {
        // A file on disk: Vite bundles a worker from its path.
        const dir = join(config.root, "node_modules/.tilia-query");
        mkdirSync(dir, { recursive: true });
        worker = posix(join(dir, "sync.js"));
        writeFileSync(worker, sync(own, name));
      }
    },
    resolveId: (id) => (id === virtual ? resolved : undefined),
    load(id) {
      if (id !== resolved) return undefined;
      return pwa
        ? page(own, worker, built() ? register(config.base) : "")
        : `export { setup } from ${JSON.stringify(own)};`;
    },
    transformIndexHtml: () =>
      built() && manifest
        ? [
            {
              tag: "link",
              attrs: { rel: "manifest", href: `${config.base}manifest.webmanifest` },
              injectTo: "head",
            },
          ]
        : [],
    generateBundle() {
      if (built() && manifest) {
        this.emitFile({
          type: "asset",
          fileName: "manifest.webmanifest",
          source: JSON.stringify({
            start_url: config.base,
            scope: config.base,
            display: "standalone",
            ...manifest,
          }),
        });
      }
    },
    writeBundle: {
      order: "post",
      sequential: true,
      // Read from the folder, which also has what Vite copied from `public`.
      handler({ dir }) {
        if (!built()) return;
        const list = files(dir);
        const hash = createHash("sha256");
        list.forEach((file) => hash.update(file).update(readFileSync(join(dir, file))));
        const version = hash.digest("hex").slice(0, 12);
        writeFileSync(join(dir, "sw.js"), serviceWorker({ name, version, files: list }));
      },
    },
  };
}
