import { mkdir, readFile, writeFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { spacingDefaults } from "@astryxdesign/core/theme";

const root = fileURLToPath(new URL("../", import.meta.url));
const out = process.argv[2];
const options = {
  absWorkingDir: root, bundle: true, format: "iife", write: false, minify: true, target: "safari18",
  define: { "process.env.NODE_ENV": '"production"' },
};
const worker = await build({ ...options, entryPoints: ["src/features/canvas-excalidraw/live/compile.worker.ts"] });
const runtime = await readFile(join(root, "public/screen-runtime/runtime.js"));
const engine = await build({
  ...options, entryPoints: ["src/features/native/mac-compiler.ts"],
  define: {
    ...options.define,
    // The browser compiler's default worker URL is module-relative. This
    // classic script supplies its own Blob worker next to the local index.
    "import.meta.url": "location.href",
    MAC_WORKER: JSON.stringify(worker.outputFiles[0].text),
  },
});
await mkdir(out, { recursive: true });
// In the app the Theme wrapper supplies spacing separately from the palette.
// The offscreen compiler has no React wrapper to inherit those tokens from.
const spacing = Object.entries(spacingDefaults).map(([key, value]) => `${key}:${value};`).join("");
const neutral = await readFile(createRequire(import.meta.url).resolve("@astryxdesign/theme-neutral/theme.css"), "utf8");
const theme = Buffer.from(`:root { ${spacing} }\n${neutral}`);
for (const [name, data] of [["canvas-engine.js", engine.outputFiles[0].contents], ["canvas-runtime.js", runtime], ["canvas-theme.css", theme]]) {
  const old = await readFile(join(out, name)).catch(() => null);
  if (!old?.equals(data)) await writeFile(join(out, name), data);
}
