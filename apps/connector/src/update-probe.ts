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
