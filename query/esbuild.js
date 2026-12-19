import esbuild from "esbuild";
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

// The published package depends on tilia and nothing else. An import of anything
// more, such as a ReScript runtime helper, would fail in a clean install.
function checkImports(allowed) {
  return {
    name: "check-imports",
    setup(build) {
      build.onEnd(({ metafile }) => {
        const errors = Object.entries(metafile?.outputs ?? {}).flatMap(([file, { imports }]) =>
          imports
            .filter(({ path }) => !allowed.includes(path))
            .map(({ path }) => ({ text: `${file} must not import "${path}"` }))
        );
        return { errors };
      });
    },
  };
}

const shared = {
  bundle: true,
  metafile: true,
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
    imports: ["tilia"],
  },
  {
    entry: "src/indexeddb.js",
    out: "dist/indexeddb",
    types: "./src/indexeddb.d.ts",
    imports: [],
  },
  {
    entry: "src/worker.js",
    out: "dist/worker",
    types: "./src/worker.d.ts",
    imports: ["tilia"],
    root: "./index",
  },
  {
    entry: "src/vite.js",
    out: "dist/vite",
    types: "./src/vite.d.ts",
    platform: "node",
    imports: ["node:crypto", "node:fs", "node:path"],
  },
];

Promise.all(
  entries.flatMap(({ entry, out, types, imports, root, platform }) => {
    const bundle = (format, extension) => {
      const roots = root ? [`${root}.${extension}`] : [];
      return esbuild.build({
        ...shared,
        platform,
        format,
        entryPoints: [entry],
        outfile: `${out}.${extension}`,
        plugins: [
          ...roots.map(queryRoot),
          tiliaRoot(),
          checkImports([...imports, ...roots]),
          copyFile(types, `${out}.d.ts`),
        ],
      });
    };
    return [bundle("cjs", "cjs"), bundle("esm", "mjs")];
  })
).catch((e) => {
  console.log(e);
  process.exit(1);
});
