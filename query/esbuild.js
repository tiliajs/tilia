import esbuild from "esbuild";
import { nodeExternalsPlugin } from "esbuild-node-externals";
import { copyFileSync } from "fs";

function copyFile(sourceFile, targetFile) {
  return {
    name: "copy-dts",
    setup(build) {
      build.onEnd(() => copyFileSync(sourceFile, targetFile));
    },
  };
}

// The app imports the root "tilia"; the same import here keeps both
// packages on one tilia instance (one module-level context).
function tiliaRoot() {
  return {
    name: "tilia-root",
    setup(build) {
      build.onResolve({ filter: /^tilia\/src\/Tilia\.mjs$/ }, () => ({
        path: "tilia",
        external: true,
      }));
    },
  };
}

// The worker entry runs the engine of the root bundle, not a copy of it. By its
// file: a package cannot import itself by name without an exports map.
function queryRoot(file) {
  return {
    name: "query-root",
    setup(build) {
      build.onResolve({ filter: /^\.\/TiliaQuery\.mjs$/ }, () => ({
        path: file,
        external: true,
      }));
    },
  };
}

const shared = {
  bundle: true,
  sourcemap: true,
  minify: process.env.CANARY ? false : true,
  target: ["esnext"],
  ignoreAnnotations: true,
};

// One bundle per entry point. `@tilia/query/indexeddb` is its own so that an
// application that persists in memory never downloads a line of IndexedDB.
const entries = [
  {
    entry: "src/index.js",
    out: "dist/index",
    types: "./src/index.d.ts",
    plugins: [tiliaRoot(), nodeExternalsPlugin()],
  },
  {
    entry: "src/indexeddb.js",
    out: "dist/indexeddb",
    types: "./src/indexeddb.d.ts",
    plugins: [nodeExternalsPlugin()],
  },
  {
    entry: "src/worker.js",
    out: "dist/worker",
    types: "./src/worker.d.ts",
    plugins: [tiliaRoot(), nodeExternalsPlugin()],
    root: "./index",
  },
  {
    entry: "src/vite.js",
    out: "dist/vite",
    types: "./src/vite.d.ts",
    platform: "node",
    plugins: [],
  },
];

Promise.all(
  entries.flatMap(({ entry, out, types, plugins, root, platform }) => {
    const bundle = (format, extension) =>
      esbuild.build({
        ...shared,
        platform,
        format,
        entryPoints: [entry],
        outfile: `${out}.${extension}`,
        plugins: [
          ...(root ? [queryRoot(`${root}.${extension}`)] : []),
          ...plugins,
          copyFile(types, `${out}.d.ts`),
        ],
      });
    return [bundle("cjs", "cjs"), bundle("esm", "mjs")];
  })
).catch((e) => {
  console.log(e);
  process.exit(1);
});
