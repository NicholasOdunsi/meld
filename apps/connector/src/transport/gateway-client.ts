import { networkInterfaces } from "node:os";
import {
  DeviceToServerMessageSchema,
  ProviderSetupStageSchema,
  ServerToDeviceMessageSchema,
  type ActiveTaskLease,
  type DeviceToServerMessage,
  type Provider,
  type ProviderSetupErrorCode,
  type ProviderSetupRejection,
  type ProviderSetupStage,
  type ProviderStatus,
  type ServerToDeviceMessage,
  type TaskErrorCode,
  type TaskEvent,
} from "@meld/contracts";
import WebSocket, { type RawData } from "ws";
import type { CredentialStore } from "../pairing/credential-store";
import { CONNECTOR_VERSION } from "../version";
import { nextBackoffDelay } from "./backoff";
import {
  createHeartbeatCoordinator,
  type HeartbeatCoordinator,
} from "./heartbeat";

const REPAIR_REQUIRED = "re-pair required";

const RECONNECT_GRACE_MS = 8_000;
const MAX_REPLAY_BYTES = 2 * 1024 * 1024;
const CHECK_MS = 5_000;
const RESUME_LOG_MS = 30_000;
/** How long the build engine may still be working after its task lost the gateway. */
const DETACHED_BUILD_MS = 10 * 60_000;
/** Long enough to unlock the Keychain if macOS asks. */
const CREDENTIAL_TIMEOUT_MS = 30_000;
const SESSION_TIMEOUT_MS = 20_000;
const PING_INTERVAL_MS = 20_000;
const PONG_TIMEOUT_MS = 10_000;

function networkSnapshot(): string {
  try {
    return Object.entries(networkInterfaces())
      .flatMap(([name, addresses]) => (addresses ?? [])
        .filter((address) => !address.internal)
        .map(({ address }) => name + ":" + address))
      .sort().join(",");
  } catch {
    return "";
  }
}

/** The forward-only order the gateway records setup stages in. */
const SETUP_STAGE_ORDER: readonly ProviderSetupStage[] =
  ProviderSetupStageSchema.options;

/** Provider-agnostic, secret-free progress lines for each setup stage. */
const SETUP_STAGE_MESSAGE: Record<ProviderSetupStage, string> = {
  installing: "Installing the managed provider.",
  authenticating: "Waiting for the provider sign-in to complete.",
  verifying: "Verifying the managed provider.",
};

interface GatewaySocketOptions {
  headers: Record<string, string>;
}

interface GatewayResponse {
  statusCode?: number;
  resume?(): void;
}

export interface GatewaySocket {
  readonly readyState: number;
  ping(): void;
  terminate(): void;
  on(event: "pong", listener: () => void): this;
  send(data: string): void;
  close(code?: number, reason?: string): void;
  on(event: "message", listener: (data: RawData) => void): this;
  on(event: "error", listener: (error: Error) => void): this;
  on(event: "close", listener: () => void): this;
  on(
    event: "unexpected-response",
    listener: (request: unknown, response: GatewayResponse) => void,
  ): this;
  removeAllListeners?(event?: string | symbol): this;
}

export type GatewaySocketFactory = (
  url: string,
  options: GatewaySocketOptions,
) => GatewaySocket;

/**
 * The cooperative progress callback the setup run drives. Mirrors the real
 * `ProviderSetupProgress` so a real `ProviderSetup` satisfies
 * {@link ProviderSetupLike} without this module depending on the setup module.
 */
export type ProviderSetupProgress = (
  stage: ProviderSetupStage,
) => void | Promise<void>;

/** The slice of the real `ProviderSetup` the gateway client drives. */
export interface ProviderSetupLike {
  connect(
    provider: Provider,
    onProgress: ProviderSetupProgress,
    signal?: AbortSignal,
  ): Promise<ProviderStatus>;
}

/** The task envelope the executor settles a completed task with. */
export interface TaskResultEnvelope {
  kind:
    | "star_route"
    | "waly_action"
    | "waly_step"
    | "waly_doc"
    | "waly_drawing"
    | "code_link"
    | "build_turn"
    | "build_approval"
    | "room_reply"
    | "prd_generate"
    | "prd_revise"
    | "prd_section_revise"
    | "prd_section_assist"
    | "user_flow_generate"
    | "design_profile_distill"
    | "design_screen_generate"
    | "design_flow_plan";
  payload: unknown;
  partial: false;
}

/** @deprecated Use TaskResultEnvelope. */
export type RoomReplyEnvelope = TaskResultEnvelope;

export interface TaskPayload {
  taskId: string;
  attemptId: string;
  provider: Provider;
  model?: string | null;
  context: unknown;
}

export type TaskEmit = (event: TaskEvent) => void;

/** The slice of the real `TaskExecutor` the gateway client drives. */
export interface TaskExecutorLike {
  execute(
    payload: TaskPayload,
    signal: AbortSignal | undefined,
    emit: TaskEmit,
  ): Promise<TaskResultEnvelope>;
  cleanup(taskId: string, attemptId: string): Promise<void>;
}

export interface BuildTaskExecutorLike {
  execute(payload: TaskPayload, signal: AbortSignal, emit: TaskEmit): Promise<TaskResultEnvelope>;
  cancel(taskId: string): Promise<void>;
}

export interface GatewayClientOptions {
  gatewayUrl: string;
  credentialStore: CredentialStore;
  requestedProvider?: Provider;
  onConnected?(): void;
  updateRequested?(busy: boolean): boolean;
  diagnostic?(line: string): void;
  networkSnapshot?(): string;
  createSocket?: GatewaySocketFactory;
  createProviderSetup(): ProviderSetupLike;
  createTaskExecutor(): TaskExecutorLike;
  buildTaskExecutor?: BuildTaskExecutorLike;
  detectProviders(): Promise<ProviderStatus[]>;
  onFenced?(lease: ActiveTaskLease): void;
  onTerminal?(reason: string): void;
}

/** One in-flight task attempt. */
type ActiveTaskRun = {
  taskId: string;
  attemptId: string;
  abortController: AbortController;
  nextSequence: number;
  terminalSent: boolean;
  // Only provider work with a bounded, complete unacknowledged suffix can resume.
  replay?: { frames: Map<number, string>; bytes: number };
  suspended?: NodeJS.Timeout;
  cleanup(): Promise<void>;
  cancel?(): Promise<void>;
};

/** One in-flight provider-setup request. */
type ActiveSetupRun = {
  requestId: string;
  provider: Provider;
  promise: Promise<void>;
};

/** The mutable bookkeeping kept alongside an {@link ActiveSetupRun}. */
interface SetupRecord {
  run: ActiveSetupRun;
  controller: AbortController;
  /** Highest stage index already forwarded, so stages never rewind or repeat. */
  lastStageIndex: number;
  /** Set once the run reaches a definitive local terminal. */
  settled: boolean;
  /** Set once a `provider.setup.failed` frame has been sent for this request. */
  failureSent: boolean;
}

function defaultSocketFactory(
  url: string,
  options: GatewaySocketOptions,
): GatewaySocket {
  return new WebSocket(url, options);
}

function runKey({ taskId, attemptId }: ActiveTaskLease): string {
  return `${taskId}:${attemptId}`;
}

function parseServerMessage(data: RawData): ServerToDeviceMessage {
  if (!Buffer.isBuffer(data)) {
    throw new Error("Gateway sent an invalid frame");
  }

  const value = JSON.parse(data.toString("utf8")) as unknown;
  return ServerToDeviceMessageSchema.parse(value);
}

function hasStringCode(error: unknown): error is { code: string } {
  return (
    error !== null &&
    typeof error === "object" &&
    "code" in error &&
    typeof (error as { code: unknown }).code === "string"
  );
}

function taskFailure(error: unknown): { code: TaskErrorCode; message: string } {
  if (hasStringCode(error)) {
    const message =
      error instanceof Error && error.message
        ? error.message
        : "The managed provider could not complete this reply.";
    return {
      code: error.code as TaskErrorCode,
      message: message.slice(0, 2_000),
    };
  }
  return {
    code: "unknown",
    message: "The managed provider failed for an unknown reason.",
  };
}

function setupFailure(error: unknown): {
  code: ProviderSetupErrorCode;
  message: string;
} {
  const fallbackMessage = "The managed provider setup could not be completed.";
  if (hasStringCode(error)) {
    const message =
      error instanceof Error && error.message ? error.message : fallbackMessage;
    return {
      code: error.code as ProviderSetupErrorCode,
      message: message.slice(0, 500),
    };
  }
  return { code: "unknown", message: fallbackMessage };
}

class CredentialTimeout extends Error {}

export class GatewayClient {
  readonly gatewayUrl: string;
  stoppedReason: string | undefined;

  private readonly credentialStore: CredentialStore;
  private drainTimer?: NodeJS.Timeout;
  private draining = false;
  private detachedBuildUntil = 0;
  private readonly updateRequested?: (busy: boolean) => boolean;
  private onConnected?: () => void;
  private readonly diagnostic: (line: string) => void;
  private readonly readNetwork: () => string;
  private watchdog?: NodeJS.Timeout;
  private readonly createSocket: GatewaySocketFactory;
  private readonly setup: ProviderSetupLike;
  private readonly executor: TaskExecutorLike;
  private readonly buildExecutor?: BuildTaskExecutorLike;
  private readonly detectProviders: () => Promise<ProviderStatus[]>;
  private readonly onFenced: (lease: ActiveTaskLease) => void;
  private readonly onTerminal: (reason: string) => void;
  private readonly claiming = new Set<string>();
  private readonly runs = new Map<string, ActiveTaskRun>();
  private readonly setups = new Map<string, SetupRecord>();
  /** Attempts that have emitted at least one event; never restarted. */
  private readonly emittedAttempts = new Set<string>();
  private socket: GatewaySocket | undefined;
  private heartbeat: HeartbeatCoordinator | undefined;
  private retryTimer: NodeJS.Timeout | undefined;
  private retryAttempt = 0;
  private running = false;
  private lifecycleGeneration = 0;
  private connectionGeneration = 0;

  constructor({
    gatewayUrl,
    credentialStore,
    onConnected,
    updateRequested,
    diagnostic = () => undefined,
    networkSnapshot: readNetwork = networkSnapshot,
    createSocket = defaultSocketFactory,
    createProviderSetup,
    createTaskExecutor,
    buildTaskExecutor,
    detectProviders,
    onFenced = () => undefined,
    onTerminal = () => undefined,
  }: GatewayClientOptions) {
    this.gatewayUrl = gatewayUrl;
    this.credentialStore = credentialStore;
    this.onConnected = onConnected;
    this.updateRequested = updateRequested;
    this.diagnostic = diagnostic;
    this.readNetwork = readNetwork;
    this.createSocket = createSocket;
    this.setup = createProviderSetup();
    this.executor = createTaskExecutor();
    this.buildExecutor = buildTaskExecutor;
    this.detectProviders = detectProviders;
    this.onFenced = onFenced;
    this.onTerminal = onTerminal;
  }

  async start(): Promise<void> {
    if (this.running) {
      return;
    }

    this.running = true;
    if (this.updateRequested) {
      const check = () => {
        const busy = this.claiming.size > 0 || this.runs.size > 0 ||
          performance.now() < this.detachedBuildUntil ||
          [...this.setups.values()].some((setup) => !setup.settled);
        this.draining = this.updateRequested!(busy);
      };
      check();
      this.drainTimer = setInterval(check, 1_000);
    }
    const lifecycle = ++this.lifecycleGeneration;
    this.stoppedReason = undefined;
    this.retryAttempt = 0;
    await this.connect(lifecycle);
  }

  stop(): void {
    this.running = false;
    clearInterval(this.drainTimer);
    this.lifecycleGeneration += 1;
    this.connectionGeneration += 1;
    this.clearRetry();
    this.stopMonitoring();
    this.abortAllRuns();
    this.abortAllSetups();
    this.emittedAttempts.clear();
    this.claiming.clear();

    const socket = this.socket;
    this.socket = undefined;
    if (socket) {
      this.diagnostic("disconnect stopped");
      this.retireSocket(socket, 1000, "Gateway client stopped");
    }
  }

  private async connect(lifecycle: number): Promise<void> {
    if (!this.isCurrentLifecycle(lifecycle)) {
      return;
    }

    const connection = ++this.connectionGeneration;
    let credential;
    try {
      credential = await this.readCredential();
    } catch (error) {
      // Keychain can be temporarily inaccessible on wake.
      if (this.isCurrentConnection(lifecycle, connection)) {
        this.diagnostic(`disconnect ${error instanceof CredentialTimeout ? "credential-read-timeout" : "credential-read-error"}`);
        this.scheduleReconnect(lifecycle);
      }
      return;
    }
    if (!this.isCurrentConnection(lifecycle, connection)) {
      return;
    }
    if (!credential) {
      this.stopTerminal(REPAIR_REQUIRED);
      return;
    }

    let socket: GatewaySocket;
    try {
      socket = this.createSocket(this.gatewayUrl, {
        headers: {
          authorization: `Device ${credential.deviceId}.${credential.deviceToken}`,
        },
      });
    } catch {
      if (this.isCurrentConnection(lifecycle, connection)) {
        this.diagnostic("disconnect socket-create-error");
        this.scheduleReconnect(lifecycle);
      }
      return;
    }

    if (!this.isCurrentConnection(lifecycle, connection)) {
      this.retireSocket(socket);
      return;
    }

    this.socket = socket;
    let failed = false;
    const failConnection = (reason: string): void => {
      if (failed || !this.isCurrentSocket(socket, lifecycle, connection)) {
        return;
      }
      failed = true;
      this.diagnostic(`disconnect ${reason}`);

      // Losing the gateway ends our build run, not the engine's.
      if ([...this.runs.values()].some((run) => run.cancel)) {
        this.detachedBuildUntil = performance.now() + DETACHED_BUILD_MS;
      }
      if (reason === "error" || reason === "close" || reason === "pong-timeout") {
        this.suspendProviderRuns();
      } else {
        this.abortAllRuns();
      }
      this.stopMonitoring();
      this.abortAllSetups();
      this.claiming.clear();
      this.retireCurrentSocket(socket, lifecycle, connection, reason !== "close");
      this.scheduleReconnect(lifecycle);
    };

    // Bound the handshake too: an open socket may never receive session.accepted.
    const started = performance.now();
    let lastTick = started;
    let lastPing = started;
    let pendingPing: number | undefined;
    let network = this.readNetwork();
    socket.on("pong", () => {
      pendingPing = undefined;
    });
    this.watchdog = setInterval(() => {
      // Node's monotonic clock ignores clock edits but, on macOS, keeps running
      // through sleep. A gap is therefore sleep or a blocked event loop, and
      // only the gateway can say whether the connection survived it.
      const now = performance.now();
      const elapsed = now - lastTick;
      const resumed = elapsed > CHECK_MS + 1_000;
      lastTick = now;
      if (elapsed >= RESUME_LOG_MS) {
        this.diagnostic(`resume after ${Math.round(elapsed / 1_000)}s, probing`);
      }
      if (!this.heartbeat) {
        // Give a buffered session.accepted a poll cycle after a gap.
        if (!resumed && now - started >= SESSION_TIMEOUT_MS) failConnection("session-timeout");
        return;
      }
      if (pendingPing !== undefined && !resumed) {
        if (now - pendingPing >= PONG_TIMEOUT_MS) failConnection("pong-timeout");
        return;
      }
      // Probe on interface changes. A VPN or temporary address can change
      // without breaking the route, so don't abort healthy active tasks.
      const current = this.readNetwork();
      if (!resumed && network === current && now - lastPing < PING_INTERVAL_MS) return;
      network = current;
      pendingPing = now;
      lastPing = now;
      try {
        socket.ping();
      } catch {
        failConnection("ping-error");
      }
    }, CHECK_MS);

    socket.on("unexpected-response", (_request, response) => {
      if (!this.isCurrentSocket(socket, lifecycle, connection)) {
        return;
      }
      response.resume?.();
      if (response.statusCode === 401) {
        failed = true;
        this.stopTerminal(REPAIR_REQUIRED);
        return;
      }
      failConnection("unexpected-response");
    });
    socket.on("error", () => failConnection("error"));
    socket.on("close", () => failConnection("close"));
    socket.on("message", (data) => {
      if (!this.isCurrentSocket(socket, lifecycle, connection)) {
        return;
      }
      try {
        const message = parseServerMessage(data);
        if (!this.isCurrentSocket(socket, lifecycle, connection)) {
          return;
        }
        this.handleMessage(message, failConnection);
      } catch {
        if (this.isCurrentSocket(socket, lifecycle, connection)) {
          socket.close(1008, "Invalid gateway protocol frame");
          failConnection("invalid-frame");
        }
      }
    });
  }

  /** Runs before the watchdog starts, so it needs its own limit. */
  private async readCredential() {
    const abort = new AbortController();
    let timer: NodeJS.Timeout | undefined;
    try {
      return await Promise.race([
        this.credentialStore.read(abort.signal),
        new Promise<never>((_resolve, reject) => {
          timer = setTimeout(() => {
            reject(new CredentialTimeout());
            abort.abort();
          }, CREDENTIAL_TIMEOUT_MS);
        }),
      ]);
    } finally {
      clearTimeout(timer);
    }
  }

  private scheduleReconnect(lifecycle: number): void {
    if (!this.isCurrentLifecycle(lifecycle) || this.retryTimer) {
      return;
    }

    const delay = nextBackoffDelay(this.retryAttempt);
    this.retryAttempt += 1;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = undefined;
      if (this.isCurrentLifecycle(lifecycle)) {
        void this.connect(lifecycle);
      }
    }, delay);
  }

  private stopTerminal(reason: string): void {
    this.running = false;
    clearInterval(this.drainTimer);
    this.lifecycleGeneration += 1;
    this.connectionGeneration += 1;
    this.stoppedReason = reason;
    this.clearRetry();
    this.stopMonitoring();
    this.abortAllRuns();
    this.abortAllSetups();
    this.emittedAttempts.clear();
    this.claiming.clear();
    const socket = this.socket;
    this.socket = undefined;
    if (socket) {
      this.diagnostic("disconnect terminal");
      this.retireSocket(socket, 1008, reason);
    }
    this.onTerminal(reason);
  }

  private isCurrentLifecycle(lifecycle: number): boolean {
    return this.running && this.lifecycleGeneration === lifecycle;
  }

  private isCurrentConnection(lifecycle: number, connection: number): boolean {
    return (
      this.isCurrentLifecycle(lifecycle) &&
      this.connectionGeneration === connection
    );
  }

  private isCurrentSocket(
    socket: GatewaySocket,
    lifecycle: number,
    connection: number,
  ): boolean {
    return (
      this.isCurrentConnection(lifecycle, connection) && this.socket === socket
    );
  }

  private retireCurrentSocket(
    socket: GatewaySocket,
    lifecycle: number,
    connection: number,
    closeSocket: boolean,
  ): void {
    if (!this.isCurrentSocket(socket, lifecycle, connection)) {
      return;
    }

    this.socket = undefined;
    this.connectionGeneration += 1;
    this.retireSocket(socket, undefined, undefined, closeSocket);
  }

  private retireSocket(
    socket: GatewaySocket,
    code?: number,
    reason?: string,
    closeSocket = true,
  ): void {
    socket.removeAllListeners?.("pong");
    socket.removeAllListeners?.("message");
    socket.removeAllListeners?.("unexpected-response");
    socket.removeAllListeners?.("close");
    if (closeSocket) {
      if (code === undefined) socket.terminate();
      else socket.close(code, reason);
    }
  }

  private clearRetry(): void {
    if (!this.retryTimer) {
      return;
    }
    clearTimeout(this.retryTimer);
    this.retryTimer = undefined;
  }

  private stopMonitoring(): void {
    clearInterval(this.watchdog);
    this.watchdog = undefined;
    this.heartbeat?.stop();
    this.heartbeat = undefined;
  }

  private abortRun(run: ActiveTaskRun): void {
    // Keep emittedAttempts across socket loss. An already streamed attempt
    // must never launch a second provider process.
    this.runs.delete(runKey(run));
    clearTimeout(run.suspended);
    run.abortController.abort();
    void run.cleanup().catch(() => undefined);
  }

  private abortAllRuns(): void {
    for (const run of this.runs.values()) this.abortRun(run);
  }

  private suspendProviderRuns(): void {
    for (const run of this.runs.values()) {
      if (!run.replay) {
        this.abortRun(run);
      } else if (!run.suspended) {
        // A failed retry must not extend the grace period.
        run.suspended = setTimeout(() => this.abortRun(run), RECONNECT_GRACE_MS);
      }
    }
  }

  private resumeRenewedRuns(leases: ActiveTaskLease[]): void {
    for (const lease of leases) {
      const run = this.runs.get(runKey(lease));
      if (!run?.suspended || !run.replay) continue;
      clearTimeout(run.suspended);
      run.suspended = undefined;
      // append_ai_task_event accepts the same sequence and payload twice.
      for (const frame of run.replay.frames.values()) this.socket?.send(frame);
    }
  }

  private sendTaskFrame(run: ActiveTaskRun, message: DeviceToServerMessage): void {
    if (!run.replay) return this.trySend(message);
    const key = message.type === "task.event" ? message.sequence : 0;
    const parsed = DeviceToServerMessageSchema.safeParse(message);
    if (!parsed.success) {
      this.diagnostic("task-frame rejected by local schema");
      this.abortRun(run);
      return;
    }
    const frame = JSON.stringify(parsed.data);
    run.replay.bytes += Buffer.byteLength(frame);
    if (run.replay.bytes > MAX_REPLAY_BYTES) {
      run.replay = undefined;
      if (run.suspended) return this.abortRun(run);
    } else {
      run.replay.frames.set(key, frame);
    }
    if (!run.suspended) {
      try {
        this.socket?.send(frame);
      } catch {
        // Keep the original frame for replay after the close event.
        this.socket?.terminate();
      }
    }
  }

  /** Cooperatively aborts every in-flight setup and drops it. */
  private abortAllSetups(): void {
    for (const record of this.setups.values()) {
      // The setup abort is cooperative — it does not kill the install, login,
      // or probe process, it only asks the run to stop at its next checkpoint.
      record.settled = true;
      record.controller.abort();
    }
    this.setups.clear();
  }

  private send(message: DeviceToServerMessage): void {
    const parsed = DeviceToServerMessageSchema.parse(message);
    if (!this.socket) {
      throw new Error("Gateway is not connected");
    }
    this.socket.send(JSON.stringify(parsed));
  }

  /** Sends a frame only while a socket is present; swallows a lost socket. */
  private trySend(message: DeviceToServerMessage): void {
    if (!this.socket) {
      return;
    }
    try {
      this.send(message);
    } catch {
      // The socket was retired between the check and the send; nothing to do.
    }
  }

  private activeTasks(): ActiveTaskLease[] {
    return [...this.runs.values()].map((run) => ({
      taskId: run.taskId,
      attemptId: run.attemptId,
    }));
  }

  private handleMessage(message: ServerToDeviceMessage, fail: (reason: string) => void): void {
    switch (message.type) {
      case "session.accepted":
        this.diagnostic("connect session.accepted");
        this.startHeartbeat(message.heartbeatSeconds, fail);
        this.publishProviderStatus();
        return;

      case "heartbeat.ack":
        this.retryAttempt = 0;
        if (this.heartbeat?.acknowledge(message.renewedTasks)) {
          this.resumeRenewedRuns(message.renewedTasks);
          this.onConnected?.();
          this.onConnected = undefined;
        }
        return;

      case "task.available":
        if (
          this.draining ||
          this.claiming.has(message.taskId) ||
          [...this.runs.values()].some((run) => run.taskId === message.taskId)
        ) {
          return;
        }
        this.claiming.add(message.taskId);
        this.send({ type: "task.claim", taskId: message.taskId });
        this.diagnostic(`task-claim ${message.taskId}`);
        return;

      case "task.payload":
        this.claiming.delete(message.taskId);
        this.startTaskRun(message);
        return;

      case "task.cancel": {
        const key = runKey(message);
        void this.runs.get(key)?.cancel?.().catch(() => {});
        this.disposeRun(key);
        this.send({
          type: "task.cancelled",
          taskId: message.taskId,
          attemptId: message.attemptId,
        });
        return;
      }

      case "task.event_ack": {
        const replay = this.runs.get(runKey(message))?.replay;
        const frame = replay?.frames.get(message.sequence);
        if (replay && frame && message.sequence > 0) {
          replay.frames.delete(message.sequence);
          replay.bytes -= Buffer.byteLength(frame);
        }
        return;
      }

      case "task.terminal_ack":
        this.disposeRun(runKey(message));
        return;

      case "task.claim_rejected":
        this.claiming.delete(message.taskId);
        return;

      case "task.operation_rejected":
        this.disposeRun(runKey(message));
        return;

      case "provider.setup":
        if (this.draining) return;
        this.startSetupRun(message.requestId, message.provider);
        return;

      case "provider.setup.rejected":
        this.handleSetupRejection(message.requestId, message.reason);
        return;
    }
  }

  private startHeartbeat(heartbeatSeconds: number, fail: (reason: string) => void): void {
    this.heartbeat?.stop();
    this.heartbeat = createHeartbeatCoordinator({
      onTimeout: () => fail("heartbeat-timeout"),
      intervalMs: heartbeatSeconds * 1_000,
      getActiveTasks: () => this.activeTasks(),
      sendHeartbeat: (activeTasks) => {
        this.trySend({
          type: "heartbeat",
          connectorVersion: CONNECTOR_VERSION,
          activeTasks,
        });
      },
      onLeaseOmitted: (lease) => {
        const key = runKey(lease);
        if (!this.runs.has(key)) {
          return;
        }
        this.disposeRun(key);
        this.onFenced(lease);
      },
    });
    this.heartbeat.start();
  }

  /** Publishes both providers' status; called after acceptance and setup. */
  private publishProviderStatus(): void {
    const connection = this.connectionGeneration;
    void this.detectProviders()
      .then((providers) => {
        if (connection !== this.connectionGeneration) return;
        this.trySend({ type: "provider.status", providers });
      })
      .catch(() => {
        // A failed detection must not tear down the connection; a later setup
        // completion will publish again.
      });
  }

  private startTaskRun(
    message: Extract<ServerToDeviceMessage, { type: "task.payload" }>,
  ): void {
    const lease = { taskId: message.taskId, attemptId: message.attemptId };
    const key = runKey(lease);

    // A repeat payload for a live run, and any attempt that already emitted
    // events, are never restarted — the executor keeps running or has settled.
    if (this.runs.has(key) || this.emittedAttempts.has(key)) {
      return;
    }

    const abortController = new AbortController();
    const isBuild = message.context.kind === "code_link" || message.context.kind === "build_turn" || message.context.kind === "build_approval";
    const build = isBuild ? this.buildExecutor : undefined;
    const run: ActiveTaskRun = {
      taskId: message.taskId,
      attemptId: message.attemptId,
      abortController,
      nextSequence: 1,
      terminalSent: false,
      replay: !isBuild && this.heartbeat ? { frames: new Map(), bytes: 0 } : undefined,
      cleanup: isBuild ? async () => {} : () => this.executor.cleanup(message.taskId, message.attemptId),
      cancel: build ? () => build.cancel(message.taskId) : undefined,
    };
    this.runs.set(key, run);

    const emit: TaskEmit = (event) => {
      if (this.runs.get(key) !== run) {
        return;
      }
      const sequence = run.nextSequence;
      run.nextSequence += 1;
      this.emittedAttempts.add(key);
      this.sendTaskFrame(run, { type: "task.event", ...lease, sequence, event });
    };

    const payload: TaskPayload = {
      taskId: message.taskId,
      attemptId: message.attemptId,
      provider: message.provider,
      model: message.model,
      context: message.context,
    };

    const execution = isBuild
      ? build?.execute(payload, abortController.signal, emit) ?? Promise.reject(new Error("Build mode is unavailable on this connector."))
      : this.executor.execute(payload, abortController.signal, emit);
    void execution
      .then((envelope) => {
        if (this.runs.get(key) !== run || run.terminalSent) {
          return;
        }
        // A cancelled or fenced run has an aborted signal and
        // must never emit a completion.
        if (abortController.signal.aborted) {
          return;
        }
        run.terminalSent = true;
        this.sendTaskFrame(run, { type: "task.complete", ...lease, result: envelope });
      })
      .catch((error: unknown) => {
        if (this.runs.get(key) !== run || run.terminalSent) {
          return;
        }
        if (abortController.signal.aborted) {
          // Deliberate abort (cancel/fence/socket loss) — no terminal frame.
          return;
        }
        run.terminalSent = true;
        // The gateway only gets a generic Build failure; keep the real reason in this Mac's agent log.
        if (isBuild) {
          console.error(`Meld build task ${message.taskId} (${message.context.kind}) failed: ${error instanceof Error ? error.message : String(error)}`);
        }
        const { code, message: failMessage } = isBuild
          ? { code: "unknown" as const, message: "Your Mac could not complete this Build mode task." }
          : taskFailure(error);
        this.sendTaskFrame(run, {
          type: "task.fail",
          ...lease,
          code,
          message: failMessage,
        });
      });
  }

  /** Aborts a task run, drops it, and disposes its workspace after settlement. */
  private disposeRun(key: string): void {
    const run = this.runs.get(key);
    this.emittedAttempts.delete(key);
    if (run) this.abortRun(run);
  }

  private startSetupRun(requestId: string, provider: Provider): void {
    // The gateway re-announces a nonterminal request about every three seconds,
    // so a repeat frame for a known request id is the same run, never a fresh
    // install. A settled record is kept so a stray re-announcement of a
    // finished request never restarts it either.
    if (this.setups.has(requestId)) {
      return;
    }

    const controller = new AbortController();
    const record: SetupRecord = {
      run: undefined as unknown as ActiveSetupRun,
      controller,
      lastStageIndex: -1,
      settled: false,
      failureSent: false,
    };

    const onProgress: ProviderSetupProgress = (stage) => {
      const index = SETUP_STAGE_ORDER.indexOf(stage);
      // Forward only strictly-advancing stages, so the sequence the gateway
      // sees never rewinds or repeats.
      if (record.settled || index <= record.lastStageIndex) {
        return;
      }
      record.lastStageIndex = index;
      this.trySend({
        type: "provider.setup.progress",
        requestId,
        provider,
        stage,
        message: SETUP_STAGE_MESSAGE[stage],
      });
    };

    const promise = this.setup
      .connect(provider, onProgress, controller.signal)
      .then((status) => {
        if (!record.settled) this.settleSetupComplete(requestId, status);
      })
      .catch((error: unknown) => {
        if (!record.settled) this.settleSetupFailed(requestId, error);
      });

    record.run = { requestId, provider, promise };
    this.setups.set(requestId, record);
  }

  private settleSetupComplete(requestId: string, status: ProviderStatus): void {
    const record = this.setups.get(requestId);
    if (!record || record.settled) {
      return;
    }
    record.settled = true;
    this.trySend({
      type: "provider.setup.complete",
      requestId,
      provider: record.run.provider,
      status,
    });
    // Republish provider status after every setup completion so the app sees
    // the newly connected provider immediately.
    this.publishProviderStatus();
  }

  private settleSetupFailed(requestId: string, error: unknown): void {
    const record = this.setups.get(requestId);
    if (!record || record.settled) {
      return;
    }
    record.settled = true;
    record.failureSent = true;
    const { code, message } = setupFailure(error);
    this.trySend({
      type: "provider.setup.failed",
      requestId,
      provider: record.run.provider,
      code,
      message,
    });
  }

  private handleSetupRejection(
    requestId: string,
    reason: ProviderSetupRejection,
  ): void {
    const record = this.setups.get(requestId);

    switch (reason) {
      case "invalid_provider_setup_progress":
        // Our stage sequence rewound or skipped relative to the gateway's.
        // Resynchronise by advancing our pointer to the furthest stage so an
        // already-recorded stage is never resent — do not fail the run.
        if (record) {
          record.lastStageIndex = SETUP_STAGE_ORDER.length - 1;
        }
        return;

      case "invalid_provider_setup_settlement":
        // The status we settled with was not installed/authenticated/supported.
        // Settle as a typed failure so the request reaches a terminal state
        // instead of hanging in `verifying`.
        if (record && !record.failureSent) {
          record.settled = true;
          record.failureSent = true;
          record.controller.abort();
          this.trySend({
            type: "provider.setup.failed",
            requestId,
            provider: record.run.provider,
            code: "verification_failed",
            message: "The managed provider did not verify as ready.",
          });
        }
        return;

      case "conflicting_provider_setup_settlement":
        // The gateway closes the socket on this; do not retry or resend.
        if (record) {
          record.settled = true;
          record.controller.abort();
        }
        return;
    }
  }
}
