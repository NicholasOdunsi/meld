import { build } from "esbuild";
import { fileURLToPath } from "node:url";

// Check in the bundle so building the Mac app never needs Node or network access.
await build({
  absWorkingDir: fileURLToPath(new URL(".", import.meta.url)),
  entryPoints: ["src/index.js"],
  outfile: "../../apps/mac/Sources/Orion/Resources/Workspace/editor.js",
  format: "iife",
  bundle: true,
  target: "safari18",
  minify: true,
  legalComments: "eof",
  loader: { ".css": "text" },
});
