import { mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import { agentLog } from "./agent-log";

it("rotates in place and retains just the previous log", () => {
  const root = mkdtempSync(join(tmpdir(), "meld-log-"));
  try {
    const file = join(root, "logs", "agent.log");
    const log = agentLog(file, 1);
    log("connect");
    const inode = statSync(file).ino;
    log("disconnect heartbeat-timeout");
    log("connect");
    expect(statSync(file).ino).toBe(inode);
    expect(readFileSync(file, "utf8")).toMatch(/^\S+Z connect\n$/);
    expect(readFileSync(file + ".1", "utf8")).toMatch(/^\S+Z disconnect heartbeat-timeout\n$/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
