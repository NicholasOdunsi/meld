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

// Poll from the same event loop that handles task.claim. Once idle has been
// acknowledged the agent admits no new work until Orion releases the drain.
// A crashed Orion must not leave the connector permanently paused.
export function updateDrain(directory: string): (busy: boolean) => boolean {
  const request = join(directory, "update-drain");
  const state = join(directory, "update-state");
  let last = "";
  return (busy) => {
    let challenge: string;
    try {
      challenge = readFileSync(request, "utf8");
      const pid = Number(challenge.split(":")[0]);
      if (!Number.isSafeInteger(pid) || pid <= 0) return false;
      process.kill(pid, 0);
    } catch {
      last = "";
      return false;
    }
    const reply = `${challenge}:${process.pid}:${busy ? "busy" : "idle"}`;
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
    return true;
  };
}
