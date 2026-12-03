import { rm } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { nodeFs, run } from "@epure/minidoc";
import { apiMd, guideMd, rescript, typescript } from "./transform-md.mjs";
import { renderRedirects } from "./redirects.mjs";

const root = new URL("../", import.meta.url);
const output = new URL("dist/", root);

/** "a|b" -> "true" when both halves match. Renders aria-selected in loops. */
function same(text) {
  const [left, right] = text.split("|");
  return String(left === right);
}

/** A CHANGELOG.md -> its newest release: "<strong>6.0.4</strong> <time>2026-12-03</time>". */
export function release(text) {
  const entry = text.match(/^- (\d{4}-\d{2}-\d{2}) \*\*([^*]+)\*\*/m);
  if (!entry) throw new Error("release: the changelog has no released entry");
  const [, date, version] = entry;
  return `<strong>${version}</strong> <time datetime="${date}">${date}</time>`;
}

export async function build() {
  await rm(output, { recursive: true, force: true });
  await run({
    fs: nodeFs(fileURLToPath(root).replace(/\/$/, "")),
    glob: "content/**/config.yaml",
    transform: { apiMd, guideMd, release, rescript, same, typescript },
  });
  await renderRedirects(fileURLToPath(output));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  await build();
}
