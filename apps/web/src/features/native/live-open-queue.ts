// Opens the person asked for start immediately, even while a warm-up is in flight.
// Other warm-ups run one at a time. A tap on a screen still waiting in that queue
// pulls it out and starts it before the rest.
export type OpenPriority = "now" | "warm";

type Slot = {
  key: string;
  priority: 0 | 1;
  started: boolean;
  run: () => Promise<unknown>;
  promise: Promise<unknown>;
  resolve: (value: unknown) => void;
  reject: (error: unknown) => void;
};

export type OpenQueue = {
  request<T>(key: string, priority: OpenPriority, run: () => Promise<T>): Promise<T>;
  promote(key: string): void;
  has(key: string): boolean;
};

export function createOpenQueue(): OpenQueue {
  const slots = new Map<string, Slot>();
  const order: string[] = [];
  let warmActive = 0;

  function pump(): void {
    for (const key of [...order]) {
      const slot = slots.get(key);
      if (!slot || slot.started || slot.priority !== 0) continue;
      begin(slot);
    }
    if (warmActive > 0) return;
    for (const key of order) {
      const slot = slots.get(key);
      if (!slot || slot.started || slot.priority !== 1) continue;
      begin(slot);
      return;
    }
  }

  function begin(slot: Slot): void {
    slot.started = true;
    const index = order.indexOf(slot.key);
    if (index >= 0) order.splice(index, 1);
    const warm = slot.priority === 1;
    if (warm) warmActive += 1;
    void (async () => {
      try {
        slot.resolve(await slot.run());
      } catch (error) {
        slot.reject(error);
      } finally {
        if (warm) warmActive -= 1;
        slots.delete(slot.key);
        pump();
      }
    })();
  }

  function promote(key: string): void {
    const queued = slots.get(key);
    if (!queued || queued.started || queued.priority === 0) return;
    queued.priority = 0;
    const at = order.indexOf(key);
    if (at > 0) {
      order.splice(at, 1);
      order.unshift(key);
    }
    pump();
  }

  return {
    request<T>(key: string, priority: OpenPriority, run: () => Promise<T>): Promise<T> {
      const existing = slots.get(key);
      if (existing) {
        if (priority === "now") promote(key);
        return existing.promise as Promise<T>;
      }
      let resolve: (value: unknown) => void = () => undefined;
      let reject: (error: unknown) => void = () => undefined;
      const promise = new Promise<unknown>((res, rej) => {
        resolve = res;
        reject = rej;
      });
      const slot: Slot = {
        key,
        priority: priority === "now" ? 0 : 1,
        started: false,
        run: run as () => Promise<unknown>,
        promise,
        resolve,
        reject,
      };
      slots.set(key, slot);
      order.push(key);
      pump();
      return promise as Promise<T>;
    },
    promote,
    has: key => slots.has(key),
  };
}
