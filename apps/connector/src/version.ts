declare const __MELD_CONNECTOR_VERSION__: string;

export const CONNECTOR_VERSION = typeof __MELD_CONNECTOR_VERSION__ === "string"
  ? __MELD_CONNECTOR_VERSION__
  : "meld-connector/development";

// Read the actual artifact, since 'tsx src/cli.ts pair' installs dist/agent.mjs.
export function bundleStamp(script: string): string {
  const header = /^\/\/ meld-build (\d+) (\d+) ([a-f0-9]+)\n/.exec(script);
  if (!header) return "source:unknown";
  return header[1] === "0" ? `source:${header[2]}:${header[3]}` : header[1]!;
}
