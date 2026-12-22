import { execFileSync } from "node:child_process";
import { defineConfig } from "tsup";

const [epoch, sha] = execFileSync("git", ["show", "-s", "--format=%ct %H", "HEAD"], {
  encoding: "utf8",
}).trim().split(" ");
const build = process.env.MELD_RELEASE_BUILD ?? "0";
if (!/^\d+$/.test(build)) throw new Error("Invalid connector build number");
const version = build === "0" ? sha : `1.0.${build}+${sha}`;

export default defineConfig({
  define: { __MELD_CONNECTOR_VERSION__: JSON.stringify(`meld-connector/${version}`) },
  entry: ["src/agent.ts", "src/cli.ts"],
  format: ["esm"],
  platform: "node",
  target: "node20",
  outDir: "dist",
  clean: true,
  splitting: false,
  sourcemap: true,
  outExtension: () => ({ js: ".mjs" }),
  banner: {
    js: [
      `// meld-build ${build} ${epoch} ${sha}`,
      'import { createRequire as __meldCreateRequire } from "node:module";',
      "const require = __meldCreateRequire(import.meta.url);",
    ].join("\n"),
  },
  noExternal: [
    "@meld/contracts",
    "@meld/device-auth",
    "@meld/prototype",
    "lucide-static",
    "ws",
    "zod",
  ],
});
