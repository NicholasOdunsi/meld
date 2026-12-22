import assert from "node:assert/strict";
import {
  copyFile,
  mkdir,
  mkdtemp,
  readFile,
  realpath,
  rm,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import process from "node:process";
import { spawnSync } from "node:child_process";
import { builtinModules } from "node:module";
import { fileURLToPath } from "node:url";

const connectorRoot = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "..",
);
const artifact = path.join(connectorRoot, "dist", "agent.mjs");
const cliArtifact = path.join(connectorRoot, "dist", "cli.mjs");
const temporaryRoot = await mkdtemp(
  path.join(tmpdir(), "meld-connector-bundle-"),
);
const nodeBuiltins = new Set([
  ...builtinModules,
  ...builtinModules.map((specifier) => `node:${specifier}`),
]);

function bareModuleSpecifiers(source) {
  const specifiers = [];
  const staticImport =
    /\b(?:import|export)\s+(?:[^"'()]*?\s+from\s*)?["']([^"']+)["']/g;
  const dynamicImport = /\bimport\(\s*["']([^"']+)["']\s*\)/g;

  for (const pattern of [staticImport, dynamicImport]) {
    for (const match of source.matchAll(pattern)) {
      const specifier = match[1];
      if (
        specifier !== undefined &&
        !nodeBuiltins.has(specifier) &&
        !specifier.startsWith("./") &&
        !specifier.startsWith("../") &&
        !specifier.startsWith("file:")
      ) {
        specifiers.push(specifier);
      }
    }
  }

  return specifiers;
}

try {
  const relocatedAgent = path.join(temporaryRoot, "agent.mjs");
  const temporaryHome = path.join(temporaryRoot, "home");
  await mkdir(temporaryHome);
  await copyFile(artifact, relocatedAgent);
  const invokedAgent = await realpath(relocatedAgent);

  const source = await readFile(relocatedAgent, "utf8");
  const header = /^\/\/ meld-build (\d+) (\d+) ([a-f0-9]+)\n/.exec(source);
  assert.ok(header, "connector has no build metadata");
  assert.equal(header[1], process.env.MELD_RELEASE_BUILD ?? "0");
  const version = header[1] === "0" ? header[3] : `1.0.${header[1]}+${header[3]}`;
  assert.deepEqual(
    bareModuleSpecifiers(source),
    [],
    "agent.mjs contains bare non-Node runtime imports",
  );
  assert.doesNotMatch(source, /\b(?:from\s+|import\s*\()["'](?:ws|zod)(?:\/|["'])/);

  // Both managed provider adapters must be bundled into the agent, not left as
  // unresolved imports. Their distinctive argument literals prove they loaded.
  assert.match(
    source,
    /--skip-git-repo-check/,
    "the Codex adapter was not bundled into agent.mjs",
  );
  assert.match(
    source,
    /--strict-mcp-config/,
    "the Claude adapter was not bundled into agent.mjs",
  );
  assert.match(
    source,
    /api\.deepseek\.com/,
    "the DeepSeek adapter was not bundled into agent.mjs",
  );
  assert.ok(source.includes("@xai-official/grok"));
  assert.ok(source.includes("provider-key.openrouter"));

  const result = spawnSync(process.execPath, [invokedAgent], {
    cwd: temporaryRoot,
    env: {
      ...process.env,
      HOME: temporaryHome,
    },
    encoding: "utf8",
    timeout: 10_000,
  });
  const diagnostic = `${result.stdout}${result.stderr}`;

  assert.equal(result.error, undefined);
  assert.notEqual(result.status, 0);
  assert.match(diagnostic, /Meld connector is not configured/);
  const log = await readFile(path.join(temporaryHome, "Library/Application Support/Meld/logs/agent.log"), "utf8");
  assert.ok(log.includes(`startup meld-connector/${version}`));
  assert.doesNotMatch(diagnostic, /ERR_MODULE_NOT_FOUND/);

  const installedCli = path.join(
    temporaryHome, "Library", "Application Support", "Meld", "connector", "current", "cli.mjs",
  );
  await mkdir(path.dirname(installedCli), { recursive: true });
  await copyFile(cliArtifact, installedCli);
  const invokedCli = await realpath(installedCli);
  const keyCommand = spawnSync(process.execPath, [invokedCli, "key", "set", "openrouter"], {
    cwd: temporaryRoot,
    env: { ...process.env, HOME: temporaryHome },
    input: "\n",
    encoding: "utf8",
    timeout: 10_000,
  });
  // Blank stdin reaches key validation without writing to the real Keychain.
  assert.equal(keyCommand.error, undefined);
  assert.equal(keyCommand.status, 1);
  assert.match(keyCommand.stderr, /That doesn't look like an OpenRouter key/);
} finally {
  await rm(temporaryRoot, { recursive: true, force: true });
}
