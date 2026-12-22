import type { ActiveTaskLease } from "@meld/contracts";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createHeartbeatCoordinator } from "./heartbeat";

const TASK_ID = "11111111-1111-4111-8111-111111111111";
const ATTEMPT_ID = "22222222-2222-4222-8222-222222222222";
const LEASE = { taskId: TASK_ID, attemptId: ATTEMPT_ID };

afterEach(() => {
  vi.useRealTimers();
});

describe("createHeartbeatCoordinator", () => {
  it("judges an acknowledgement against only the heartbeat request snapshot", () => {
    vi.useFakeTimers();
    const activeTasks: ActiveTaskLease[] = [];
    const sendHeartbeat = vi.fn();
    const onLeaseOmitted = vi.fn();
    const coordinator = createHeartbeatCoordinator({
      onTimeout: vi.fn(),
      intervalMs: 30_000,
      getActiveTasks: () => activeTasks,
      sendHeartbeat,
      onLeaseOmitted,
    });

    coordinator.start();
    expect(sendHeartbeat).toHaveBeenCalledWith([]);

    activeTasks.push(LEASE);
    coordinator.acknowledge([]);

    expect(onLeaseOmitted).not.toHaveBeenCalled();

    vi.advanceTimersByTime(30_000);
    expect(sendHeartbeat).toHaveBeenLastCalledWith([LEASE]);

    coordinator.acknowledge([]);
    expect(onLeaseOmitted).toHaveBeenCalledOnce();
    expect(onLeaseOmitted).toHaveBeenCalledWith(LEASE);
  });

  it("expires a silent request once and ignores late acknowledgements", () => {
    vi.useFakeTimers();
    const sendHeartbeat = vi.fn();
    const onTimeout = vi.fn();
    const onLeaseOmitted = vi.fn();
    const coordinator = createHeartbeatCoordinator({
      intervalMs: 1_000,
      getActiveTasks: () => [LEASE],
      sendHeartbeat,
      onTimeout,
      onLeaseOmitted,
    });

    coordinator.start();
    vi.advanceTimersByTime(14_999);
    expect(onTimeout).not.toHaveBeenCalled();
    vi.advanceTimersByTime(251);
    expect(onTimeout).toHaveBeenCalledOnce();
    coordinator.acknowledge([]);
    vi.advanceTimersByTime(30_000);
    expect(onLeaseOmitted).not.toHaveBeenCalled();
    expect(sendHeartbeat).toHaveBeenCalledOnce();
  });
});
