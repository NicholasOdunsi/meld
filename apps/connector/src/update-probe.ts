import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

// Capture only at process startup. A running agent must never confirm a
// replacement that Orion is about to start, even if it happens to reconnect.
export function updateProbe(directory: string): (() => void) | undefined {
  const token = join(directory, "update-token");
  let challenge: string;
  try {
    challenge = readFileSync(token, "utf8");
  } catch {
    return;
  }
  const ack = join(directory, "update-ack");
  return () => {
    try {
      if (readFileSync(token, "utf8") !== challenge) return;
      writeFileSync(ack + ".tmp", challenge, { mode: 0o600 });
      renameSync(ack + ".tmp", ack);
    } catch {
      // Orion may already have timed out and removed the challenge.
    }
  };
}

// Orion restarts a drained agent within seconds and confirms it within a minute.
const PAUSE_LIMIT_MS = 5 * 60_000;

// Poll from the same event loop that handles task.claim, so reporting idle and
// refusing new work happen together. A busy agent keeps claiming: a build that
// waits for approval can only finish once the approval task is claimed.
// A crashed Orion must not leave the connector paused, even if its PID is reused.
export function updateDrain(directory: string): (busy: boolean) => boolean {
  const request = join(directory, "update-drain");
  const state = join(directory, "update-state");
  let challenge = "";
  let pausedAt: number | undefined;
  let last = "";
  return (busy) => {
    try {
      const current = readFileSync(request, "utf8");
      if (current !== challenge) {
        challenge = current;
        pausedAt = undefined;
      }
      const pid = Number(challenge.split(":")[0]);
      if (!Number.isSafeInteger(pid) || pid <= 0) return false;
      process.kill(pid, 0);
    } catch {
      last = "";
      return false;
    }
    if (!busy) pausedAt ??= performance.now();
    const paused = !busy && performance.now() - pausedAt! < PAUSE_LIMIT_MS;
    const reply = `${challenge}:${process.pid}:${paused ? "idle" : "busy"}`;
    if (reply !== last) {
      try {
        writeFileSync(state + ".tmp", reply, { mode: 0o600 });
        renameSync(state + ".tmp", state);
        last = reply;
      } catch {
        // Without a matching idle response Orion won't restart us.
        return false;
      }
    }
    return paused;
  };
}
