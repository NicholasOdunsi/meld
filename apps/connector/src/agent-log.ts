import { appendFileSync, chmodSync, copyFileSync, mkdirSync, statSync, truncateSync } from "node:fs";
import { dirname } from "node:path";

/** Keep launchd's stdout/stderr descriptors on the current inode across rotation. */
export function agentLog(file: string, maxBytes = 2 * 1024 * 1024) {
  return (line: string): void => {
    try {
      mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
      const current = statSync(file, { throwIfNoEntry: false });
      if (current) chmodSync(file, 0o600);
      if (statSync(file + ".1", { throwIfNoEntry: false })) chmodSync(file + ".1", 0o600);
      if ((current?.size ?? 0) >= maxBytes) {
        copyFileSync(file, file + ".1");
        chmodSync(file + ".1", 0o600);
        truncateSync(file);
      }
      appendFileSync(file, `${new Date().toISOString()} ${line}\n`, { mode: 0o600 });
    } catch {
      // A logging failure must never prevent recovery or a task claim.
      console.error(line);
    }
  };
}
