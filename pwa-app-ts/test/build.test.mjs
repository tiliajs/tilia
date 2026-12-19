// What the switch makes, and what it does not make without it.
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";
import { build } from "vite";

const root = fileURLToPath(new URL("..", import.meta.url));
const dirs = [];
after(() => dirs.forEach((dir) => rmSync(dir, { recursive: true })));

const output = async (mode, base = "/") => {
  const outDir = mkdtempSync(join(tmpdir(), "pwa-app-"));
  dirs.push(outDir);
  await build({ root, mode, base, logLevel: "error", build: { outDir, emptyOutDir: true } });
  const files = readdirSync(outDir, { recursive: true }).filter((file) => /\.\w+$/.test(file));
  return { files, read: (file) => readFileSync(join(outDir, file), "utf8") };
};

test("a normal build has no worker and no manifest", async () => {
  const { files, read } = await output("production");
  assert.deepEqual(files.filter((file) => !file.startsWith("assets")).sort(), [
    "icon.svg",
    "index.html",
  ]);
  const scripts = files.filter((file) => file.endsWith(".js"));
  assert.equal(scripts.length, 1);
  assert.doesNotMatch(read(scripts[0]), /SharedWorker|serviceWorker/);
  assert.doesNotMatch(read("index.html"), /manifest/);
});

test("a PWA keeps every file of the build", async () => {
  const { files, read } = await output("pwa");
  const listed = JSON.parse(read("sw.js").match(/const files = new Set\((.*)\);/)[1]);
  assert.deepEqual(listed.sort(), files.filter((file) => file !== "sw.js").sort());
  assert.equal(files.filter((file) => file.endsWith(".js") && file !== "sw.js").length, 2);
});

test("a PWA keeps to its base", async () => {
  const { files, read } = await output("pwa", "/cards/");
  const manifest = JSON.parse(read("manifest.webmanifest"));
  assert.equal(manifest.start_url, "/cards/");
  assert.equal(manifest.scope, "/cards/");
  assert.equal(manifest.display, "standalone");
  assert.equal(manifest.name, "Cards");
  assert.match(read("index.html"), /rel="manifest" href="\/cards\/manifest.webmanifest"/);
  const scripts = files.filter((file) => /^assets.*\.js$/.test(file)).map(read);
  assert.ok(scripts.some((script) => script.includes("/cards/sw.js")));
});

test("the service worker changes only with the files", async () => {
  const [one, two] = [await output("pwa"), await output("pwa")];
  assert.equal(one.read("sw.js"), two.read("sw.js"));
});
