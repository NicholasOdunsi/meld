import { mkdtempSync, readFileSync, rmSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { updateDrain, updateProbe } from "../update-probe";
import { EventEmitter } from "node:events";
import type {
  ActiveTaskLease,
  AIContextPackage,
  DeviceToServerMessage,
  Provider,
  ProviderStatus,
  RoomReplyResult,
  ServerToDeviceMessage,
  TaskEvent,
} from "@meld/contracts";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  MemoryCredentialStore,
  type CredentialStore,
  type DeviceCredential,
} from "../pairing/credential-store";
import {
  GatewayClient,
  type GatewayClientOptions,
  type GatewaySocket,
  type GatewaySocketFactory,
  type ProviderSetupLike,
  type ProviderSetupProgress,
  type RoomReplyEnvelope,
  type TaskEmit,
  type TaskExecutorLike,
  type TaskPayload,
} from "./gateway-client";

const DEVICE_ID = "40000000-0000-0000-0000-000000000001";
const TASK_ID = "11111111-1111-4111-8111-111111111111";
const OTHER_TASK_ID = "77777777-7777-4777-8777-777777777777";
const ATTEMPT_ID = "22222222-2222-4222-8222-222222222222";
const REQUEST_ID = "66666666-6666-4666-8666-666666666666";

const CODEX_STATUS: ProviderStatus = {
  provider: "codex",
  installation: "installed",
  version: "1.0.0",
  authentication: "authenticated",
  compatibility: "supported",
};

const CLAUDE_NOT_INSTALLED: ProviderStatus = {
  provider: "claude",
  installation: "not_installed",
  version: null,
  authentication: "unknown",
  compatibility: "unavailable",
};

function roomReply(response: string): RoomReplyResult {
  return {
    response,
    citedMessageIds: [],
    citedEvidenceIds: [],
    assumptions: [],
  suggestedNextQuestions: [],
  webSources: [],
  };
}

function contextPackage(): AIContextPackage {
  return {
    taskId: TASK_ID,
    initiatingUserId: "33333333-3333-4333-8333-333333333333",
    workspaceId: "44444444-4444-4444-8444-444444444444",
    roomId: "55555555-5555-4555-8555-555555555555",
    kind: "room_reply",
    agentKind: "product",
    researchScope: "room",
    instruction: "Write a concise answer.",
    messages: [],
    attachments: [],
    evidence: [],
    decisions: [],
  };
}

function taskPayloadMessage(
  provider: Provider = "codex",
  model?: string,
): Extract<ServerToDeviceMessage, { type: "task.payload" }> {
  return {
    type: "task.payload",
    taskId: TASK_ID,
    attemptId: ATTEMPT_ID,
    provider,
    ...(model ? { model } : {}),
    context: contextPackage(),
  };
}

function buildPayloadMessage(): Extract<ServerToDeviceMessage, { type: "task.payload" }> {
  return {
    ...taskPayloadMessage(),
    context: {
      kind: "build_turn",
      starTaskId: TASK_ID,
      sourceMessageId: REQUEST_ID,
      projectId: OTHER_TASK_ID,
      engineProjectId: "project",
      text: "Build it",
    },
  };
}

class RecordingSocket extends EventEmitter implements GatewaySocket {
  readonly sent: DeviceToServerMessage[] = [];
  readonly closeCalls: Array<{
    code: number | undefined;
    reason: string | undefined;
  }> = [];
  readyState = 1;
  ping = vi.fn();
  terminate = vi.fn(() => {
    this.readyState = 3;
  });

  constructor(
    readonly url: string,
    readonly headers: Record<string, string>,
  ) {
    super();
  }

  send(data: string): void {
    this.sent.push(JSON.parse(data) as DeviceToServerMessage);
  }

  close(code?: number, reason?: string): void {
    this.closeCalls.push({ code, reason });
    this.readyState = 3;
  }

  emitMessage(message: ServerToDeviceMessage): void {
    this.emit("message", Buffer.from(JSON.stringify(message)));
  }

  emitUnexpectedResponse(statusCode: number): void {
    this.emit("unexpected-response", {}, { statusCode });
  }

  sentOfType<T extends DeviceToServerMessage["type"]>(
    type: T,
  ): Extract<DeviceToServerMessage, { type: T }>[] {
    return this.sent.filter(
      (message): message is Extract<DeviceToServerMessage, { type: T }> =>
        message.type === type,
    );
  }
}

function recordingSocketFactory() {
  const created: RecordingSocket[] = [];
  const create: GatewaySocketFactory = (url, options) => {
    const socket = new RecordingSocket(url, options.headers);
    created.push(socket);
    return socket;
  };

  return {
    create,
    created,
    last() {
      const socket = created.at(-1);
      if (!socket) {
        throw new Error("No socket was created");
      }
      return socket;
    },
  };
}

interface SetupInvocation {
  provider: Provider;
  onProgress: ProviderSetupProgress;
  signal: AbortSignal | undefined;
  resolve(status: ProviderStatus): void;
  reject(error: unknown): void;
}

function fakeProviderSetup() {
  const invocations: SetupInvocation[] = [];
  const connect = vi.fn(
    (
      provider: Provider,
      onProgress: ProviderSetupProgress,
      signal?: AbortSignal,
    ) =>
      new Promise<ProviderStatus>((resolve, reject) => {
        invocations.push({ provider, onProgress, signal, resolve, reject });
      }),
  );
  const setup: ProviderSetupLike = { connect };
  return { setup, connect, invocations };
}

interface ExecuteInvocation {
  payload: TaskPayload;
  signal: AbortSignal | undefined;
  emit: TaskEmit;
  resolve(envelope: RoomReplyEnvelope): void;
  reject(error: unknown): void;
}

function fakeTaskExecutor() {
  const invocations: ExecuteInvocation[] = [];
  const execute = vi.fn(
    (payload: TaskPayload, signal: AbortSignal | undefined, emit: TaskEmit) =>
      new Promise<RoomReplyEnvelope>((resolve, reject) => {
        invocations.push({ payload, signal, emit, resolve, reject });
      }),
  );
  const cleanup = vi.fn(async () => {});
  const executor: TaskExecutorLike = { execute, cleanup };
  return { executor, execute, cleanup, invocations };
}

function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>((fulfill) => {
    resolve = fulfill;
  });
  return { promise, resolve };
}

function deferredCredentialStore(
  ...reads: Array<Promise<DeviceCredential | null>>
): CredentialStore {
  return {
    save: () => Promise.resolve(),
    read: () => {
      const next = reads.shift();
      if (!next) {
        throw new Error("Unexpected credential read");
      }
      return next;
    },
    delete: () => Promise.resolve(),
    probe: () => Promise.resolve(true),
  };
}

async function credentialStore(): Promise<MemoryCredentialStore> {
  const store = new MemoryCredentialStore();
  await store.save({ deviceId: DEVICE_ID, deviceToken: "dt_secret" });
  return store;
}

interface Harness {
  client: GatewayClient;
  sockets: ReturnType<typeof recordingSocketFactory>;
  setup: ReturnType<typeof fakeProviderSetup>;
  executor: ReturnType<typeof fakeTaskExecutor>;
  detectProviders: ReturnType<typeof vi.fn>;
}

const clients = new Set<GatewayClient>();

async function makeClient(
  overrides: Partial<GatewayClientOptions> = {},
  statuses: ProviderStatus[] = [CODEX_STATUS, CLAUDE_NOT_INSTALLED],
): Promise<Harness> {
  const sockets = recordingSocketFactory();
  const setup = fakeProviderSetup();
  const executor = fakeTaskExecutor();
  const detectProviders = vi.fn(async () => statuses);
  const client = new GatewayClient({
    gatewayUrl: "ws://127.0.0.1:8787/ws",
    credentialStore: await credentialStore(),
    networkSnapshot: () => "wifi",
    createSocket: sockets.create,
    requestedProvider: "codex",
    createProviderSetup: () => setup.setup,
    createTaskExecutor: () => executor.executor,
    detectProviders,
    ...overrides,
  });
  clients.add(client);
  return { client, sockets, setup, executor, detectProviders };
}

/** Lets queued microtasks (settled fake promises) run before assertions. */
async function flush(): Promise<void> {
  await Promise.resolve();
  await Promise.resolve();
}

afterEach(() => {
  for (const client of clients) client.stop();
  clients.clear();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("GatewayClient lifecycle", () => {
  it("reads its credential from the store and presents it as a device header", async () => {
    const { client, sockets } = await makeClient();

    await client.start();

    expect(sockets.last().headers.authorization).toBe(
      `Device ${DEVICE_ID}.dt_secret`,
    );
  });

  it("stops permanently when the gateway rejects the credential", async () => {
    vi.useFakeTimers();
    const onTerminal = vi.fn();
    const { client, sockets } = await makeClient({ onTerminal });

    await client.start();
    sockets.last().emitUnexpectedResponse(401);
    await vi.advanceTimersByTimeAsync(60_000);

    expect(sockets.created).toHaveLength(1);
    expect(client.stoppedReason).toBe("re-pair required");
    expect(sockets.last().closeCalls).toContainEqual({
      code: 1008,
      reason: "re-pair required",
    });
    expect(onTerminal).toHaveBeenCalledWith("re-pair required");
  });

  it("exits terminally and reports re-pair when no credential exists", async () => {
    const onTerminal = vi.fn();
    const { client, sockets } = await makeClient({
      credentialStore: new MemoryCredentialStore(),
      onTerminal,
    });

    await client.start();

    expect(sockets.created).toHaveLength(0);
    expect(client.stoppedReason).toBe("re-pair required");
    expect(onTerminal).toHaveBeenCalledWith("re-pair required");
  });

  it("does not let a pending read from a stopped lifecycle overwrite a restarted connection", async () => {
    const firstRead = deferred<DeviceCredential | null>();
    const secondRead = deferred<DeviceCredential | null>();
    const { client, sockets } = await makeClient({
      credentialStore: deferredCredentialStore(
        firstRead.promise,
        secondRead.promise,
      ),
    });

    const firstStart = client.start();
    client.stop();
    const restarted = client.start();

    secondRead.resolve({ deviceId: DEVICE_ID, deviceToken: "current_secret" });
    await restarted;
    firstRead.resolve({ deviceId: DEVICE_ID, deviceToken: "stale_secret" });
    await firstStart;

    expect(sockets.created).toHaveLength(1);
    expect(sockets.last().headers.authorization).toBe(
      `Device ${DEVICE_ID}.current_secret`,
    );
  });

  it("confirms the startup challenge only after a real heartbeat round trip", async () => {
    vi.useFakeTimers();
    const root = mkdtempSync(join(tmpdir(), "meld-update-"));
    try {
      const token = join(root, "update-token");
      const ack = join(root, "update-ack");
      expect(updateProbe(root)).toBeUndefined();
      writeFileSync(token, "previous");
      const stale = updateProbe(root);
      writeFileSync(token, "current");
      stale?.();
      expect(existsSync(ack)).toBe(false);

      const { client, sockets } = await makeClient({ onConnected: updateProbe(root) });
      await client.start();
      const socket = sockets.last();
      socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
      socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 1 });
      expect(existsSync(ack)).toBe(false);
      socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
      expect(readFileSync(ack, "utf8")).toBe("current");
      rmSync(ack);
      await vi.advanceTimersByTimeAsync(1_000);
      socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
      expect(existsSync(ack)).toBe(false);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("keeps claiming while busy and pauses only once it reports idle", async () => {
    vi.useFakeTimers();
    const root = mkdtempSync(join(tmpdir(), "meld-drain-"));
    try {
      const request = join(root, "update-drain");
      const status = () => readFileSync(join(root, "update-state"), "utf8");
      const { client, sockets } = await makeClient({ updateRequested: updateDrain(root) });
      await client.start();
      const socket = sockets.last();
      socket.emitMessage({ type: "task.available", taskId: TASK_ID });
      writeFileSync(request, `${process.pid}:update`);
      await vi.advanceTimersByTimeAsync(1_000);
      expect(status()).toMatch(/:busy$/);
      socket.emitMessage(taskPayloadMessage());
      await vi.advanceTimersByTimeAsync(1_000);
      expect(status()).toMatch(/:busy$/);

      // A build waiting for approval finishes only if its approval is claimed.
      socket.emitMessage({ type: "task.available", taskId: OTHER_TASK_ID });
      expect(socket.sentOfType("task.claim")).toHaveLength(2);
      socket.emitMessage({ type: "task.claim_rejected", taskId: OTHER_TASK_ID, reason: "claim_lost" });

      socket.emitMessage({ type: "task.terminal_ack", taskId: TASK_ID, attemptId: ATTEMPT_ID, status: "completed" });
      await vi.advanceTimersByTimeAsync(1_000);
      expect(status()).toMatch(/:idle$/);
      socket.emitMessage({ type: "task.available", taskId: TASK_ID });
      expect(socket.sentOfType("task.claim")).toHaveLength(2);
      rmSync(request);
      await vi.advanceTimersByTimeAsync(1_000);
      socket.emitMessage({ type: "task.available", taskId: TASK_ID });
      expect(socket.sentOfType("task.claim")).toHaveLength(3);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("stays busy after losing the gateway during a build the engine is still running", async () => {
    vi.useFakeTimers();
    const updateRequested = vi.fn(() => false);
    const { client, sockets } = await makeClient({
      updateRequested,
      buildTaskExecutor: { execute: () => new Promise(() => undefined), cancel: async () => undefined },
    });
    await client.start();
    const socket = sockets.last();
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    socket.emitMessage(buildPayloadMessage());
    socket.emit("close");
    await vi.advanceTimersByTimeAsync(2_000);
    expect(updateRequested).toHaveBeenLastCalledWith(true);
    sockets.last().emitMessage({ type: "session.accepted", heartbeatSeconds: 3_600 });
    sockets.last().ping.mockImplementation(() => { sockets.last().emit("pong"); });
    await vi.advanceTimersByTimeAsync(10 * 60_000);
    expect(updateRequested).toHaveBeenLastCalledWith(false);
  });

  it("terminates a silent gateway, registers again and reclaims pending work", async () => {
    vi.useFakeTimers();
    const diagnostic = vi.fn();
    const { client, sockets } = await makeClient({ diagnostic });
    await client.start();
    const first = sockets.last();
    const accepted = { type: "session.accepted", heartbeatSeconds: 30 } as const;
    const available = { type: "task.available", taskId: TASK_ID } as const;
    first.emitMessage(accepted);
    first.emitMessage(available);
    first.ping.mockImplementation(() => { first.emit("pong"); });
    await vi.advanceTimersByTimeAsync(60_250);
    expect(first.terminate).toHaveBeenCalledOnce();
    expect(diagnostic).toHaveBeenCalledWith("disconnect heartbeat-timeout");
    expect(sockets.created).toHaveLength(1);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(sockets.created).toHaveLength(2);
    const second = sockets.last();
    expect(second.headers.authorization).toBe(first.headers.authorization);
    second.emitMessage(accepted);
    second.emitMessage(available);
    await flush();
    expect(second.sentOfType("heartbeat")).toHaveLength(1);
    expect(second.sentOfType("provider.status")).toHaveLength(1);
    expect(second.sentOfType("task.claim")).toEqual([{ type: "task.claim", taskId: TASK_ID }]);
    expect(diagnostic).toHaveBeenCalledWith(`task-claim ${TASK_ID}`);
    expect(JSON.stringify(diagnostic.mock.calls)).not.toContain("dt_secret");
    client.stop();
  });

  it("ignores wall-clock changes in either direction", async () => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.ping.mockImplementation(() => { socket.emit("pong"); });
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    socket.emitMessage(taskPayloadMessage());
    for (const change of [600_000, -1_200_000]) {
      vi.setSystemTime(Date.now() + change);
      await vi.advanceTimersByTimeAsync(15_000);
    }
    expect(socket.terminate).not.toHaveBeenCalled();
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);
  });

  // Node's macOS clock keeps running through sleep, so sleep and a blocked
  // event loop look the same. Only the gateway's answer tells them apart.
  it.each(["dead", "healthy"])("probes at once after a long gap with a %s connection", async (state) => {
    vi.useFakeTimers();
    const diagnostic = vi.fn();
    const { client, sockets, executor } = await makeClient({ diagnostic });
    await client.start();
    const socket = sockets.last();
    const lease = { taskId: TASK_ID, attemptId: ATTEMPT_ID };
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 3_600 });
    socket.emitMessage(taskPayloadMessage());
    socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [lease] });
    await vi.advanceTimersByTimeAsync(5_000);
    expect(socket.ping).not.toHaveBeenCalled();

    const clock = performance.now.bind(performance);
    vi.spyOn(performance, "now").mockImplementation(() => clock() + 600_000);
    if (state === "healthy") socket.ping.mockImplementation(() => { socket.emit("pong"); });
    await vi.advanceTimersByTimeAsync(5_000);
    expect(socket.ping).toHaveBeenCalledOnce();
    expect(diagnostic).toHaveBeenCalledWith("resume after 605s, probing");
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);

    await vi.advanceTimersByTimeAsync(11_000);
    expect(socket.terminate).toHaveBeenCalledTimes(state === "dead" ? 1 : 0);
    expect(sockets.created).toHaveLength(state === "dead" ? 2 : 1);
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);
  });

  it("releases the update pause if Orion never finishes", async () => {
    vi.useFakeTimers();
    const root = mkdtempSync(join(tmpdir(), "meld-drain-"));
    try {
      const request = join(root, "update-drain");
      const status = () => readFileSync(join(root, "update-state"), "utf8");
      writeFileSync(request, `${process.pid}:update`);
      const drain = updateDrain(root);
      expect(drain(false)).toBe(true);
      await vi.advanceTimersByTimeAsync(4 * 60_000);
      expect(drain(false)).toBe(true);
      await vi.advanceTimersByTimeAsync(60_000);
      expect(drain(false)).toBe(false);
      expect(status()).toMatch(/:busy$/);
      writeFileSync(request, `${process.pid}:retry`);
      expect(drain(false)).toBe(true);
      expect(status()).toBe(`${process.pid}:retry:${process.pid}:idle`);
      // A request left behind by an Orion that has exited is ignored.
      writeFileSync(request, "99999999:gone");
      expect(drain(false)).toBe(false);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("renews a long task over multiple heartbeat periods and reports a version", async () => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.ping.mockImplementation(() => { socket.emit("pong"); });
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    socket.emitMessage(taskPayloadMessage());
    const lease = { taskId: TASK_ID, attemptId: ATTEMPT_ID };
    for (let i = 0; i < 4; i++) {
      await vi.advanceTimersByTimeAsync(30_000);
      const request = socket.sentOfType("heartbeat").at(-1)!;
      expect(request.connectorVersion).toMatch(/^meld-connector\/(?!0\.0\.0).+/);
      expect(request.activeTasks).toEqual([lease]);
      socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [lease] });
    }
    expect(socket.sentOfType("heartbeat")).toHaveLength(5);
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);
  });

  it("fences a task on a missing heartbeat ack even when pongs continue", async () => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.ping.mockImplementation(() => { socket.emit("pong"); });
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    socket.emitMessage(taskPayloadMessage());
    await vi.advanceTimersByTimeAsync(59_999);
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(251);
    expect(executor.invocations[0]!.signal?.aborted).toBe(true);
    expect(socket.terminate).toHaveBeenCalledOnce();
  });

  it("lets buffered acks and pongs run after an event-loop stall and ignores clock edits", async () => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    socket.emitMessage(taskPayloadMessage());
    vi.setSystemTime(Date.now() + 10_000);
    await vi.advanceTimersByTimeAsync(5_000);
    vi.setSystemTime(Date.now() - 5_000);
    await vi.advanceTimersByTimeAsync(15_000);
    expect(socket.ping).toHaveBeenCalledOnce();
    // Jump both clocks without running intermediate timer callbacks.
    const clock = performance.now.bind(performance);
    vi.spyOn(performance, "now").mockImplementation(() => clock() + 35_000);
    vi.setSystemTime(Date.now() + 35_000);
    await vi.advanceTimersByTimeAsync(5_000);
    socket.emit("pong");
    socket.ping.mockImplementation(() => { socket.emit("pong"); });
    await vi.advanceTimersByTimeAsync(35_000);
    socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    await vi.advanceTimersByTimeAsync(500);
    expect(socket.terminate).not.toHaveBeenCalled();
    expect(executor.invocations[0]!.signal?.aborted).toBe(false);
  });

  it("probes a network change and reconnects only when a pong is lost", async () => {
    vi.useFakeTimers();
    let network = "wifi";
    const { client, sockets } = await makeClient({ networkSnapshot: () => network });
    await client.start();
    const first = sockets.last();
    first.emitMessage({ type: "session.accepted", heartbeatSeconds: 60 });
    first.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    network = "ethernet";
    await vi.advanceTimersByTimeAsync(5_000);
    expect(first.ping).toHaveBeenCalledOnce();
    first.emit("pong");
    await vi.advanceTimersByTimeAsync(20_000);
    expect(first.terminate).not.toHaveBeenCalled();
    expect(first.ping).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(11_000);
    expect(first.terminate).toHaveBeenCalledOnce();
    expect(sockets.created).toHaveLength(2);
    client.stop();
    expect(vi.getTimerCount()).toBe(0);
  });

  it("bounds a connection that never receives session acceptance", async () => {
    vi.useFakeTimers();
    const { client, sockets } = await makeClient();
    await client.start();
    await vi.advanceTimersByTimeAsync(21_000);
    expect(sockets.created).toHaveLength(2);
    client.stop();
  });

  it("ignores stale setup completion when the new session repeats a request", async () => {
    vi.useFakeTimers();
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const request = { type: "provider.setup", requestId: REQUEST_ID, provider: "codex" } as const;
    sockets.last().emitMessage(request);
    sockets.last().emit("close");
    await vi.advanceTimersByTimeAsync(1_000);
    const second = sockets.last();
    second.emitMessage(request);
    setup.invocations[0]!.resolve(CODEX_STATUS);
    await flush();
    expect(second.sentOfType("provider.setup.complete")).toHaveLength(0);
    setup.invocations[1]!.resolve(CODEX_STATUS);
    await flush();
    expect(second.sentOfType("provider.setup.complete")).toHaveLength(1);
  });

  it("keeps retrying when the gateway is merely unreachable", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets } = await makeClient();

    await client.start();
    sockets.last().emit("error", new Error("ECONNREFUSED"));
    await vi.advanceTimersByTimeAsync(500);

    expect(sockets.created).toHaveLength(2);
    expect(client.stoppedReason).toBeUndefined();
  });

  it("does not schedule duplicate retries for error and close from one socket", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets } = await makeClient();

    await client.start();
    const socket = sockets.last();
    socket.emit("error", new Error("ECONNREFUSED"));
    socket.emit("close");
    await vi.advanceTimersByTimeAsync(5_000);

    expect(sockets.created).toHaveLength(2);
  });

  it("ignores a 401 emitted by a retired socket", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets } = await makeClient();

    await client.start();
    const retired = sockets.last();
    retired.emit("error", new Error("ECONNREFUSED"));
    await vi.advanceTimersByTimeAsync(500);
    const current = sockets.last();

    retired.emitUnexpectedResponse(401);

    expect(client.stoppedReason).toBeUndefined();
    expect(current.closeCalls).toHaveLength(0);
  });

  it("ignores messages emitted by a retired socket", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets } = await makeClient();

    await client.start();
    const retired = sockets.last();
    retired.emit("error", new Error("ECONNREFUSED"));
    await vi.advanceTimersByTimeAsync(500);
    const current = sockets.last();

    retired.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    await flush();

    expect(current.sentOfType("provider.status")).toHaveLength(0);
  });
});

describe("GatewayClient provider status", () => {
  it("publishes both providers, including a not-installed one, after acceptance", async () => {
    const { client, sockets, detectProviders } = await makeClient();

    await client.start();
    sockets.last().emitMessage({
      type: "session.accepted",
      heartbeatSeconds: 30,
    });
    await flush();

    expect(detectProviders).toHaveBeenCalled();
    expect(sockets.last().sentOfType("provider.status")).toContainEqual({
      type: "provider.status",
      providers: [CODEX_STATUS, CLAUDE_NOT_INSTALLED],
    });
  });
});

describe("GatewayClient provider setup", () => {
  it("treats repeated setup announcements for one request id as a single run", async () => {
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const socket = sockets.last();

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });

    expect(setup.connect).toHaveBeenCalledTimes(1);
    expect(setup.invocations).toHaveLength(1);
  });

  it("forwards progress then a completion, and republishes provider status", async () => {
    const { client, sockets, setup, detectProviders } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    await flush();
    const before = detectProviders.mock.calls.length;

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    const invocation = setup.invocations[0]!;
    await invocation.onProgress("installing");
    await invocation.onProgress("authenticating");
    await invocation.onProgress("verifying");
    invocation.resolve(CODEX_STATUS);
    await flush();

    expect(
      socket.sentOfType("provider.setup.progress").map((frame) => frame.stage),
    ).toEqual(["installing", "authenticating", "verifying"]);
    expect(socket.sentOfType("provider.setup.complete")).toContainEqual(
      expect.objectContaining({
        type: "provider.setup.complete",
        requestId: REQUEST_ID,
        provider: "codex",
        status: CODEX_STATUS,
      }),
    );
    expect(detectProviders.mock.calls.length).toBeGreaterThan(before);
  });

  it("settles a failed setup with a typed failure frame", async () => {
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const socket = sockets.last();

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    setup.invocations[0]!.reject(
      Object.assign(new Error("nope"), { code: "authentication_failed" }),
    );
    await flush();

    expect(socket.sentOfType("provider.setup.failed")).toContainEqual(
      expect.objectContaining({
        type: "provider.setup.failed",
        requestId: REQUEST_ID,
        provider: "codex",
        code: "authentication_failed",
      }),
    );
  });

  it("resynchronises rather than resending a rejected stage", async () => {
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const socket = sockets.last();

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    const invocation = setup.invocations[0]!;
    await invocation.onProgress("installing");

    socket.emitMessage({
      type: "provider.setup.rejected",
      requestId: REQUEST_ID,
      reason: "invalid_provider_setup_progress",
    });
    await invocation.onProgress("installing");
    await invocation.onProgress("authenticating");

    const stages = socket
      .sentOfType("provider.setup.progress")
      .map((frame) => frame.stage);
    expect(stages.filter((stage) => stage === "installing")).toHaveLength(1);
    expect(socket.sentOfType("provider.setup.failed")).toHaveLength(0);
  });

  it("settles as a typed failure when a settlement is rejected", async () => {
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const socket = sockets.last();

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    setup.invocations[0]!.resolve(CODEX_STATUS);
    await flush();

    socket.emitMessage({
      type: "provider.setup.rejected",
      requestId: REQUEST_ID,
      reason: "invalid_provider_setup_settlement",
    });
    await flush();

    expect(socket.sentOfType("provider.setup.failed")).toContainEqual(
      expect.objectContaining({
        type: "provider.setup.failed",
        requestId: REQUEST_ID,
        provider: "codex",
        code: "verification_failed",
      }),
    );
  });

  it("does not retry after a conflicting settlement rejection", async () => {
    const { client, sockets, setup } = await makeClient();
    await client.start();
    const socket = sockets.last();

    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    setup.invocations[0]!.resolve(CODEX_STATUS);
    await flush();

    socket.emitMessage({
      type: "provider.setup.rejected",
      requestId: REQUEST_ID,
      reason: "conflicting_provider_setup_settlement",
    });
    socket.emitMessage({
      type: "provider.setup",
      requestId: REQUEST_ID,
      provider: "codex",
    });
    await flush();

    expect(setup.connect).toHaveBeenCalledTimes(1);
    expect(socket.sentOfType("provider.setup.failed")).toHaveLength(0);
  });
});

describe("GatewayClient task execution", () => {
  it("starts the executor for the provider named in the payload", async () => {
    const { client, sockets, executor } = await makeClient();
    await client.start();

    sockets.last().emitMessage(taskPayloadMessage("claude"));

    expect(executor.execute).toHaveBeenCalledTimes(1);
    expect(executor.invocations[0]!.payload).toMatchObject({
      taskId: TASK_ID,
      attemptId: ATTEMPT_ID,
      provider: "claude",
    });
  });

  it("forwards the selected model with the task payload", async () => {
    const { client, sockets, executor } = await makeClient();
    await client.start();

    sockets.last().emitMessage(taskPayloadMessage("codex", "gpt-5.4"));

    expect(executor.invocations[0]!.payload).toMatchObject({
      provider: "codex",
      model: "gpt-5.4",
    });
  });

  it("assigns monotonically increasing sequence numbers to events", async () => {
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage(taskPayloadMessage());
    const { emit } = executor.invocations[0]!;

    const events: TaskEvent[] = [
      { type: "progress", label: "Starting" },
      { type: "text.delta", text: "Hello" },
      { type: "progress", label: "Finishing", percent: 100 },
    ];
    for (const event of events) {
      emit(event);
    }

    expect(
      socket.sentOfType("task.event").map((frame) => frame.sequence),
    ).toEqual([1, 2, 3]);
  });

  it("waits for the terminal acknowledgement before cleaning up", async () => {
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage(taskPayloadMessage());

    executor.invocations[0]!.resolve({
      kind: "room_reply",
      payload: roomReply("Answer."),
      partial: false,
    });
    await flush();

    expect(socket.sentOfType("task.complete")).toHaveLength(1);
    expect(executor.cleanup).not.toHaveBeenCalled();

    socket.emitMessage({
      type: "task.terminal_ack",
      taskId: TASK_ID,
      attemptId: ATTEMPT_ID,
      status: "completed",
    });
    await flush();

    expect(executor.cleanup).toHaveBeenCalledWith(TASK_ID, ATTEMPT_ID);
  });

  it("aborts the run and reports cancellation on task.cancel", async () => {
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage(taskPayloadMessage());
    const invocation = executor.invocations[0]!;

    socket.emitMessage({
      type: "task.cancel",
      taskId: TASK_ID,
      attemptId: ATTEMPT_ID,
    });

    expect(invocation.signal?.aborted).toBe(true);
    expect(socket.sentOfType("task.cancelled")).toHaveLength(1);
    expect(executor.cleanup).toHaveBeenCalledWith(TASK_ID, ATTEMPT_ID);
  });

  it("aborts the run when its heartbeat lease is omitted", async () => {
    vi.useFakeTimers();
    const onFenced = vi.fn<(lease: ActiveTaskLease) => void>();
    const { client, sockets, executor } = await makeClient({ onFenced });

    await client.start();
    const socket = sockets.last();
    socket.emitMessage({ type: "session.accepted", heartbeatSeconds: 1 });
    socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    socket.emitMessage(taskPayloadMessage());
    const invocation = executor.invocations[0]!;
    invocation.emit({ type: "progress", label: "Working", percent: 10 });
    invocation.emit({ type: "text.delta", text: "partial" });

    await vi.advanceTimersByTimeAsync(1_000);
    expect(socket.sent).toContainEqual(
      expect.objectContaining({
        type: "heartbeat",
        activeTasks: [{ taskId: TASK_ID, attemptId: ATTEMPT_ID }],
      }),
    );

    socket.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    const eventCount = socket.sentOfType("task.event").length;
    await vi.advanceTimersByTimeAsync(10_000);

    expect(eventCount).toBe(2);
    expect(invocation.signal?.aborted).toBe(true);
    expect(onFenced).toHaveBeenCalledWith({
      taskId: TASK_ID,
      attemptId: ATTEMPT_ID,
    });
    expect(socket.sentOfType("task.event")).toHaveLength(eventCount);
  });

  it("resumes only a renewed attempt and replays unacknowledged output in order", async () => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const first = sockets.last();
    const accepted = { type: "session.accepted", heartbeatSeconds: 30 } as const;
    const lease = { taskId: TASK_ID, attemptId: ATTEMPT_ID };
    first.emitMessage(accepted);
    first.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    first.emitMessage(taskPayloadMessage());
    const task = executor.invocations[0]!;
    task.emit({ type: "text.delta", text: "A" });
    first.emitMessage({ type: "task.event_ack", ...lease, sequence: 1 });
    task.emit({ type: "text.delta", text: "B" });
    first.emit("close");
    task.emit({ type: "text.delta", text: "C" });
    await vi.advanceTimersByTimeAsync(1_000);
    const second = sockets.last();
    second.emitMessage(accepted);
    expect(second.sentOfType("heartbeat")[0]?.activeTasks).toEqual([lease]);
    task.resolve({ kind: "room_reply", payload: roomReply("ABC"), partial: false });
    await flush();
    expect(second.sentOfType("task.event")).toHaveLength(0);
    expect(second.sentOfType("task.complete")).toHaveLength(0);
    second.emitMessage({ type: "heartbeat.ack", renewedTasks: [lease] });
    expect(second.sentOfType("task.event").map((frame) => frame.sequence)).toEqual([2, 3]);
    expect(second.sentOfType("task.complete")).toHaveLength(1);
    await vi.advanceTimersByTimeAsync(8_000);
    expect(task.signal?.aborted).toBe(false);
    expect(executor.execute).toHaveBeenCalledOnce();
  });

  it.each(["omitted", "expired"])("stops suspended work if renewal is %s", async (reason) => {
    vi.useFakeTimers();
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const first = sockets.last();
    const accepted = { type: "session.accepted", heartbeatSeconds: 30 } as const;
    first.emitMessage(accepted);
    first.emitMessage(taskPayloadMessage());
    const task = executor.invocations[0]!;
    first.emit("close");
    await vi.advanceTimersByTimeAsync(1_000);
    const second = sockets.last();
    second.emitMessage(accepted);
    expect(task.signal?.aborted).toBe(false);
    task.emit({ type: "text.delta", text: "held" });
    if (reason === "omitted") second.emitMessage({ type: "heartbeat.ack", renewedTasks: [] });
    else await vi.advanceTimersByTimeAsync(7_000);
    expect(task.signal?.aborted).toBe(true);
    expect(second.sentOfType("task.event")).toHaveLength(0);
  });

  it("aborts work without an accepted session when the socket is lost", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const socket = sockets.last();
    socket.emitMessage(taskPayloadMessage());
    const invocation = executor.invocations[0]!;

    socket.emit("error", new Error("ECONNRESET"));
    await vi.advanceTimersByTimeAsync(500);

    expect(invocation.signal?.aborted).toBe(true);
  });

  it("does not restart an attempt that already emitted events after reconnect", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const { client, sockets, executor } = await makeClient();
    await client.start();
    const first = sockets.last();
    first.emitMessage(taskPayloadMessage());
    executor.invocations[0]!.emit({ type: "text.delta", text: "started" });

    first.emit("error", new Error("ECONNRESET"));
    await vi.advanceTimersByTimeAsync(500);
    const second = sockets.last();
    second.emitMessage({ type: "session.accepted", heartbeatSeconds: 30 });
    second.emitMessage(taskPayloadMessage());
    await flush();

    expect(executor.execute).toHaveBeenCalledTimes(1);
  });
});
