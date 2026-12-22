import type { ActiveTaskLease } from "@meld/contracts";

const MIN_ACK_TIMEOUT_MS = 15_000;

interface HeartbeatCoordinatorOptions {
  onTimeout(): void;
  intervalMs: number;
  getActiveTasks(): ActiveTaskLease[];
  sendHeartbeat(activeTasks: ActiveTaskLease[]): void;
  onLeaseOmitted(lease: ActiveTaskLease): void;
}

export interface HeartbeatCoordinator {
  start(): void;
  acknowledge(renewedTasks: ActiveTaskLease[]): boolean;
  stop(): void;
}

function leaseKey({ taskId, attemptId }: ActiveTaskLease): string {
  return `${taskId}:${attemptId}`;
}

export function createHeartbeatCoordinator({
  intervalMs,
  onTimeout,
  getActiveTasks,
  sendHeartbeat,
  onLeaseOmitted,
}: HeartbeatCoordinatorOptions): HeartbeatCoordinator {
  let running = false;
  let timer: NodeJS.Timeout | undefined;
  let inFlightSnapshot: ActiveTaskLease[] | undefined;

  function sendNext(): void {
    if (!running || inFlightSnapshot) {
      return;
    }

    inFlightSnapshot = getActiveTasks().map(
      ({ taskId, attemptId }) => ({ taskId, attemptId }),
    );
    function expire(): void {
      running = false;
      inFlightSnapshot = undefined;
      onTimeout();
    }
    // Match the gateway's two heartbeat periods. Give a queued ack a poll
    // cycle before expiring, even if a stall held the event loop past deadline.
    timer = setTimeout(() => {
      timer = setTimeout(expire, 250);
    }, Math.max(MIN_ACK_TIMEOUT_MS, intervalMs * 2));
    sendHeartbeat(inFlightSnapshot);
  }

  return {
    start() {
      if (running) {
        return;
      }
      running = true;
      sendNext();
    },

    acknowledge(renewedTasks) {
      const sentTasks = inFlightSnapshot;
      if (!running || !sentTasks) {
        return false;
      }
      clearTimeout(timer);
      inFlightSnapshot = undefined;

      const renewed = new Set(renewedTasks.map(leaseKey));
      for (const sentTask of sentTasks) {
        if (!renewed.has(leaseKey(sentTask))) {
          onLeaseOmitted(sentTask);
        }
      }

      if (running) {
        timer = setTimeout(sendNext, intervalMs);
      }
      return true;
    },

    stop() {
      running = false;
      inFlightSnapshot = undefined;
      if (timer) {
        clearTimeout(timer);
        timer = undefined;
      }
    },
  };
}
