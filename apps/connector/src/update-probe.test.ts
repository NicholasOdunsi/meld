import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { updateDrain } from "./update-probe";

let root: string;
const engine = { hasActiveBuild: vi.fn(async () => false), stop: vi.fn(async () => undefined) };
const ask = (name: string, pid = process.pid) => writeFileSync(join(root, "update-drain"), `${pid}:${name}`);
const reply = () => readFileSync(join(root, "update-state"), "utf8").split(":").at(-1);

beforeEach(() => {
  vi.useFakeTimers();
  root = mkdtempSync(join(tmpdir(), "meld-drain-"));
  engine.hasActiveBuild.mockReset().mockResolvedValue(false);
  engine.stop.mockReset().mockResolvedValue(undefined);
});
afterEach(() => {
  vi.useRealTimers();
  rmSync(root, { recursive: true, force: true });
});

/** Polls once a second like the gateway client and returns the last answer. */
async function poll(drain: (busy: boolean) => boolean, times: number, busy = false): Promise<boolean> {
  let paused = false;
  for (let i = 0; i < times; i++) {
    paused = drain(busy);
    await vi.advanceTimersByTimeAsync(1_000);
  }
  return paused;
}

it("reports idle only after the build engine has exited", async () => {
  let exited: () => void = () => undefined;
  engine.stop.mockImplementation(() => new Promise((resolve) => { exited = () => resolve(undefined); }));
  const drain = updateDrain(root, engine);
  ask("update");
  expect(await poll(drain, 4)).toBe(true);
  expect(engine.stop).toHaveBeenCalledOnce();
  expect(reply()).toBe("busy");
  exited();
  await poll(drain, 1);
  await poll(drain, 1);
  expect(reply()).toBe("idle");
});

it.each(["running", "unreachable"])("keeps claiming and never stops an engine whose build is %s", async (state) => {
  engine.hasActiveBuild.mockImplementation(async () => {
    if (state === "unreachable") throw new Error("offline");
    return true;
  });
  const drain = updateDrain(root, engine);
  ask("update");
  expect(await poll(drain, 30)).toBe(false);
  expect(reply()).toBe("busy");
  expect(engine.stop).not.toHaveBeenCalled();
  expect(engine.hasActiveBuild.mock.calls.length).toBeLessThanOrEqual(4);

  engine.hasActiveBuild.mockResolvedValue(false);
  expect(await poll(drain, 14)).toBe(true);
  expect(reply()).toBe("idle");
});

it("checks the engine again if work arrives before the pause", async () => {
  const drain = updateDrain(root, engine);
  ask("update");
  await poll(drain, 1);
  await poll(drain, 1, true);
  expect(engine.stop).not.toHaveBeenCalled();
  await poll(drain, 3);
  expect(engine.hasActiveBuild).toHaveBeenCalledTimes(2);
  expect(reply()).toBe("idle");
});

it("releases the pause if the engine never stops", async () => {
  engine.stop.mockRejectedValue(new Error("not permitted"));
  const drain = updateDrain(root, engine);
  ask("update");
  expect(await poll(drain, 4 * 60)).toBe(true);
  expect(await poll(drain, 65)).toBe(false);
  expect(reply()).toBe("busy");
});

it("releases the pause if Orion never finishes", async () => {
  const drain = updateDrain(root, engine);
  ask("update");
  expect(await poll(drain, 4 * 60)).toBe(true);
  expect(await poll(drain, 65)).toBe(false);
  expect(reply()).toBe("busy");
  ask("retry");
  expect(await poll(drain, 4)).toBe(true);
  expect(reply()).toBe("idle");
  // A request left behind by an Orion that has exited is ignored.
  ask("gone", 99999999);
  expect(drain(false)).toBe(false);
});
