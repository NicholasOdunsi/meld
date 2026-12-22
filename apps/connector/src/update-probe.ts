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
const ENGINE_RETRY_MS = 10_000;

export interface DrainableEngine {
  /** Rejects if the engine can't say, which counts as active. */
  hasActiveBuild(): Promise<boolean>;
  stop(): Promise<void>;
}

interface Round {
  challenge: string;
  /** The engine runs in its own process group and would outlive a restart. */
  engine: "unchecked" | "checking" | "clear" | "stopping" | "stopped";
  retryAt: number;
  pausedAt?: number;
}

// Poll from the same event loop that handles task.claim, so pausing and
// refusing new work happen together. A busy agent keeps claiming: a build that
// waits for approval can only finish once the approval task is claimed.
// A crashed Orion must not leave the connector paused, even if its PID is reused.
export function updateDrain(directory: string, engine: DrainableEngine): (busy: boolean) => boolean {
  const request = join(directory, "update-drain");
  const state = join(directory, "update-state");
  let round: Round = { challenge: "", engine: "unchecked", retryAt: 0 };
  let last = "";

  function advanceEngine(current: Round, now: number): void {
    if (current.engine === "unchecked" && now >= current.retryAt) {
      current.engine = "checking";
      current.retryAt = now + ENGINE_RETRY_MS;
      void engine.hasActiveBuild().catch(() => true).then((active) => {
        if (current.engine === "checking") current.engine = active ? "unchecked" : "clear";
      });
    } else if (current.engine === "clear") {
      current.engine = "stopping";
      current.pausedAt ??= now;
      void engine.stop().then(
        () => { current.engine = "stopped"; },
        () => { current.engine = "clear"; },
      );
    }
  }

  return (busy) => {
    try {
      const challenge = readFileSync(request, "utf8");
      if (challenge !== round.challenge) round = { challenge, engine: "unchecked", retryAt: 0 };
      const pid = Number(challenge.split(":")[0]);
      if (!Number.isSafeInteger(pid) || pid <= 0) return false;
      process.kill(pid, 0);
    } catch {
      last = "";
      return false;
    }
    const now = performance.now();
    const expired = round.pausedAt !== undefined && now - round.pausedAt >= PAUSE_LIMIT_MS;
    if (busy) {
      // New work may have started a build since the engine was checked.
      round.engine = "unchecked";
      round.retryAt = 0;
    } else if (!expired) {
      advanceEngine(round, now);
    }
    const paused = !busy && !expired && (round.engine === "stopping" || round.engine === "stopped");
    const reply = `${round.challenge}:${process.pid}:${paused && round.engine === "stopped" ? "idle" : "busy"}`;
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
