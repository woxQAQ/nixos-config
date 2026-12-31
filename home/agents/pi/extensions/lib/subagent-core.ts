// Core subagent coordinator: manages attempt lifecycle, cross-runtime sidecar
// synchronization, event-driven waits, tool-activity aggregation, and usage
// accounting behind a UI-free interface.

import { randomBytes } from "node:crypto";
import * as path from "node:path";
import type { AssistantMessage, Message } from "@earendil-works/pi-ai";
import type { AgentSessionEvent } from "@earendil-works/pi-coding-agent";
import { resolveModel } from "./model-choice.ts";
import type {
  SubagentCreateResult,
  SubagentCreatedSummary,
  SubagentEndStatus,
  SubagentFinishedEvent,
  SubagentSpec,
  SubagentUsage,
} from "./subagent-bus.ts";
import { runSubagentSession, type SubagentRunner } from "./subagent-session.ts";
import {
  MemorySubagentStore,
  type AttemptActivity,
  type SubagentAttempt,
  type SubagentStore,
  type ThinkingLevel,
  type ToolActivity,
} from "./subagent-store.ts";

export type {
  AttemptActivity,
  SubagentAttempt,
  ThinkingLevel,
  ToolActivity,
} from "./subagent-store.ts";
export type { SubagentRunner } from "./subagent-session.ts";

export const DEFAULT_WAIT_TIMEOUT_MS = 120_000;
const DEFAULT_EXTERNAL_POLL_MS = 200;
const DEFAULT_EXTERNAL_SYNC_MS = 1_000;

export type SubagentStatus = "running" | SubagentEndStatus | "interrupted";

/** Pure data snapshot extracted from the host session context for dispatch. */
export interface DispatchContext {
  readonly cwd: string;
  readonly availableModels: readonly string[];
  readonly inheritedModel?: string;
  readonly thinkingLevel?: ThinkingLevel;
  readonly isProjectTrusted: () => boolean;
}

export interface SubagentUsageEntry {
  readonly kind: "subagent";
  readonly provider: string;
  readonly model: string;
  readonly usage: AssistantMessage["usage"];
  readonly note: string;
}

export type SubagentDomainEvent =
  | { readonly type: "changed"; readonly runningCount: number }
  | { readonly type: "usage"; readonly entry: SubagentUsageEntry }
  | {
      readonly type: "finished";
      readonly event: SubagentFinishedEvent;
      readonly attempt: number;
      readonly notifyRequested: boolean;
    }
  | { readonly type: "storage_error"; readonly error: Error };

export type SubagentObserver = (event: SubagentDomainEvent) => void;

/** Lightweight read-only view with zero transcript I/O, safe for TUI render loops. */
export interface SubagentSnapshot {
  readonly id: string;
  readonly attempt: number;
  readonly task: string;
  readonly model: string;
  readonly cwd: string;
  readonly status: SubagentStatus;
  readonly canRetry: boolean;
  readonly isLocal: boolean;
  readonly startedAt: number;
  readonly finishedAt?: number;
  readonly elapsedSeconds: number;
  readonly error?: string;
  readonly usage: Readonly<SubagentUsage>;
  readonly activity?: Readonly<AttemptActivity>;
  readonly activeTool?: string;
}

export interface SubagentReport {
  readonly id: string;
  readonly attempt: number;
  readonly task: string;
  readonly model: string;
  readonly status: SubagentStatus;
  readonly canRetry: boolean;
  readonly elapsedSeconds: number;
  readonly output?: string;
  readonly error?: string;
  readonly usage: Readonly<SubagentUsage>;
  readonly activity?: Readonly<AttemptActivity>;
}

export interface SubagentReportBatch {
  readonly results: readonly SubagentReport[];
  readonly pendingIds: readonly string[];
  readonly unknown: readonly string[];
  readonly isError: boolean;
}

export interface SubagentRetryResult {
  readonly retried: readonly { readonly id: string; readonly attempt: number }[];
  readonly failures: readonly string[];
}

export interface SubagentDestroyResult {
  readonly destroyed: readonly string[];
  readonly failures: readonly string[];
}

export interface SubagentWaitOptions {
  readonly until?: "all" | "any";
  readonly timeoutMs?: number;
  readonly signal?: AbortSignal;
}

export interface SubagentCoordinatorOptions {
  /** Defaults to `MemorySubagentStore` (ephemeral in-memory session). */
  readonly store?: SubagentStore;
  /** Defaults to `runSubagentSession` (real Pi SDK child session). */
  readonly runner?: SubagentRunner;
  /** Poll interval when waiting on attempts owned by another Pi runtime. Default 200ms. */
  readonly externalPollMs?: number;
  /** Background sync interval while foreign running attempts exist. Default 1000ms. */
  readonly externalSyncMs?: number;
}

export interface SubagentCoordinator {
  /** Restore/refresh non-local attempts from the store and publish updated counts. */
  sync(): void;
  /** Abort all active local attempts, wait for them to settle, and silence observers. Idempotent. */
  close(): Promise<void>;

  create(
    specs: readonly SubagentSpec[],
    ctx: DispatchContext,
    options?: { readonly notify?: boolean },
  ): SubagentCreateResult;

  retry(
    ids: readonly string[],
    ctx: DispatchContext,
    options?: { readonly notify?: boolean },
  ): SubagentRetryResult;

  destroy(ids: readonly string[]): SubagentDestroyResult;

  inspect(ids: readonly string[]): SubagentReportBatch;
  wait(ids: readonly string[], options?: SubagentWaitOptions): Promise<SubagentReportBatch>;

  /** All visible non-destroyed attempts sorted by `startedAt` descending. */
  list(): SubagentSnapshot[];
  get(id: string): SubagentSnapshot | undefined;
  /** O(1) memory array for live attempts; reads transcript from the store once settled. */
  readMessages(id: string, attempt?: number): readonly Message[];

  /** Subscribe to domain events. The returned unsubscribe callback is idempotent. */
  subscribe(observer: SubagentObserver): () => void;
}

interface SubagentHandle {
  record: SubagentAttempt;
  /** Present for attempts launched in this runtime until safely persisted on settle. */
  messages?: Message[];
  controller?: AbortController;
  stopStatus?: SubagentEndStatus;
  notifyRequested: boolean;
  done?: Promise<void>;
}

// ---------------------------------------------------------------------------
// In-process helpers (activity tracking, usage, liveness)
// ---------------------------------------------------------------------------

function emptyUsage(): SubagentUsage {
  return { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: 0, turns: 0 };
}

function pidIsAlive(pid: number | undefined): boolean {
  if (!pid) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return (error as NodeJS.ErrnoException).code !== "ESRCH";
  }
}

function statusOf({ record, messages }: SubagentHandle): SubagentStatus {
  if (record.status !== "running" || messages) return record.status;
  return pidIsAlive(record.ownerPid) ? "running" : "interrupted";
}

function canRetryStatus(status: SubagentStatus): boolean {
  return status === "failed" || status === "aborted" || status === "interrupted";
}

function elapsedSecondsOf(record: SubagentAttempt): number {
  const end = record.finishedAt ?? Date.now();
  return Math.round((end - record.startedAt) / 1000);
}

function compact(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const line = value.trim().replace(/\s+/g, " ");
  return line.length > 180 ? `${line.slice(0, 179)}…` : line || undefined;
}

// Retain only the command or path so file contents from write/edit stay out of sidecar metadata.
function toolTarget(tool: string, args?: Record<string, unknown>): string | undefined {
  return compact(tool === "bash" ? args?.command : args?.path);
}

function addActivity(previous: AttemptActivity | undefined, entry: ToolActivity): AttemptActivity {
  const writes = previous ? [...previous.writes] : [];
  const commands = previous ? [...previous.commands] : [];
  if (entry.state !== "started") {
    const recent =
      entry.tool === "bash"
        ? commands
        : entry.tool === "write" || entry.tool === "edit"
          ? writes
          : undefined;
    if (recent) {
      recent.push(entry);
      if (recent.length > 4) recent.shift();
    }
  }
  return { latest: entry, writes, commands };
}

function toolOutcome(
  tool: string,
  result:
    | { structuredContent?: { exit_code?: unknown }; content?: { type: string; text?: string }[] }
    | undefined,
): Pick<ToolActivity, "exitCode" | "summary"> {
  if (tool !== "bash") return {};
  const exitCode = result?.structuredContent?.exit_code;
  const text = result?.content?.findLast((part) => part.type === "text")?.text;
  return {
    exitCode: typeof exitCode === "number" ? exitCode : undefined,
    summary: compact(text?.trimEnd().split("\n").at(-1)),
  };
}

// Older sidecars carry message records without tool-execution snapshots. A tool
// result proves execution; an assistant's proposed call alone does not.
function activityFromMessages(messages: readonly Message[]): AttemptActivity | undefined {
  const targets = new Map<string, string | undefined>();
  let activity: AttemptActivity | undefined;
  for (const message of messages) {
    if (message.role === "assistant") {
      for (const part of message.content) {
        if (part.type === "toolCall") targets.set(part.id, toolTarget(part.name, part.arguments));
      }
    } else if (message.role === "toolResult") {
      for (const call of message.nestedCalls?.calls ?? []) {
        if (call.status === "unfinished") continue;
        activity = addActivity(activity, {
          tool: call.name,
          target: toolTarget(call.name, call.arguments),
          at: message.timestamp,
          state: call.status,
          summary: compact(call.error),
        });
      }
      activity = addActivity(activity, {
        tool: message.toolName,
        target: targets.get(message.toolCallId),
        at: message.timestamp,
        state: message.isError ? "error" : "ok",
        ...toolOutcome(message.toolName, message),
      });
      targets.delete(message.toolCallId);
    }
  }
  return activity;
}

function finalOutput(messages: readonly Message[]): string {
  for (let i = messages.length - 1; i >= 0; i--) {
    const msg = messages[i];
    if (msg.role === "assistant") {
      const text = msg.content
        .flatMap((part) => (part.type === "text" ? [part.text] : []))
        .join("\n");
      if (text.trim()) return text;
    }
  }
  return "";
}

function toError(error: unknown): Error {
  return error instanceof Error ? error : new Error(String(error));
}

// ---------------------------------------------------------------------------
// Coordinator implementation
// ---------------------------------------------------------------------------

export function createSubagentCoordinator(
  options: SubagentCoordinatorOptions = {},
): SubagentCoordinator {
  const store: SubagentStore = options.store ?? new MemorySubagentStore();
  const runner: SubagentRunner = options.runner ?? runSubagentSession;
  const externalPollMs = options.externalPollMs ?? DEFAULT_EXTERNAL_POLL_MS;
  const externalSyncMs = options.externalSyncMs ?? DEFAULT_EXTERNAL_SYNC_MS;

  const registry = new Map<string, SubagentHandle>();
  const active = new Set<SubagentHandle>();
  const observers = new Set<SubagentObserver>();
  const waiters = new Set<() => void>();

  let externalTicker: ReturnType<typeof setInterval> | undefined;
  let closed = false;
  let closing: Promise<void> | undefined;

  function emit(event: SubagentDomainEvent): void {
    if (closed) return;
    for (const observer of [...observers]) {
      try {
        observer(event);
      } catch {
        // Isolate observer failures so one consumer cannot disrupt state transitions.
      }
    }
  }

  function wakeWaiters(): void {
    if (waiters.size === 0) return;
    for (const wake of [...waiters]) wake();
  }

  function countRunning(): { total: number; foreign: number } {
    let total = 0;
    let foreign = 0;
    for (const handle of registry.values()) {
      if (statusOf(handle) !== "running") continue;
      total++;
      if (!handle.messages) foreign++;
    }
    return { total, foreign };
  }

  function syncExternalTicker(hasForeignRunning: boolean): void {
    if (!closed && hasForeignRunning && externalTicker === undefined) {
      externalTicker = setInterval(() => {
        for (const [id, handle] of registry) {
          if (handle.messages || handle.record.status !== "running") continue;
          try {
            syncHandle(id);
          } catch (error) {
            emit({ type: "storage_error", error: toError(error) });
          }
        }
        notifyChanged();
        wakeWaiters();
      }, externalSyncMs);
      externalTicker.unref?.();
    } else if ((!hasForeignRunning || closed) && externalTicker !== undefined) {
      clearInterval(externalTicker);
      externalTicker = undefined;
    }
  }

  function notifyChanged(): void {
    const { total, foreign } = countRunning();
    syncExternalTicker(foreign > 0);
    emit({ type: "changed", runningCount: total });
  }

  function syncHandle(id: string): SubagentHandle | undefined {
    const current = registry.get(id);
    if (current?.controller) return current;
    const record = store.latest(id);
    if (!record || record.status === "destroyed") {
      registry.delete(id);
      return undefined;
    }
    if (
      current?.record.attempt === record.attempt &&
      (current.messages || current.record.status !== "running")
    ) {
      return current;
    }
    const restored: SubagentHandle = { record, notifyRequested: false };
    registry.set(id, restored);
    return restored;
  }

  function restoreAll(): void {
    for (const id of store.ids()) {
      try {
        syncHandle(id);
      } catch (error) {
        emit({ type: "storage_error", error: toError(error) });
      }
    }
  }

  function readHandleMessages(handle: SubagentHandle): readonly Message[] {
    return handle.messages ?? store.messages(handle.record);
  }

  function stopHandle(handle: SubagentHandle, status: SubagentEndStatus): void {
    if (handle.stopStatus) return;
    handle.stopStatus = status;
    handle.controller?.abort();
  }

  function launch(
    record: SubagentAttempt,
    parent: Pick<DispatchContext, "cwd" | "isProjectTrusted">,
    notifyRequested: boolean,
  ): void {
    if (closed) throw new Error("Subagent session is closed");
    store.save(record, "reserve");
    const controller = new AbortController();
    const messages: Message[] = [];
    const handle: SubagentHandle = {
      record,
      messages,
      controller,
      notifyRequested,
    };
    registry.set(record.id, handle);
    active.add(handle);
    let storageFailed = false;

    const finish = (status: SubagentEndStatus) => {
      record.status = status;
      record.finishedAt = Date.now();
      delete record.ownerPid;
      delete handle.controller;
      active.delete(handle);
      try {
        store.save(record);
        if (!storageFailed) delete handle.messages;
      } catch (error) {
        emit({ type: "storage_error", error: toError(error) });
      }
      wakeWaiters();
      if (closed) return;
      const event: SubagentFinishedEvent = {
        id: record.id,
        task: record.task,
        status,
        output: finalOutput(messages),
        error: record.error,
        usage: { ...record.usage },
        startedAt: record.startedAt,
        finishedAt: record.finishedAt,
      };
      emit({
        type: "finished",
        event,
        attempt: record.attempt,
        notifyRequested: handle.notifyRequested,
      });
      notifyChanged();
    };

    const stopForStorageError = (error: unknown) => {
      storageFailed = true;
      record.error = `Could not save ${record.id}: ${toError(error).message}`;
      stopHandle(handle, "failed");
    };

    const toolTargets = new Map<string, string | undefined>();
    const onEvent = (event: AgentSessionEvent) => {
      if (event.type === "agent_settled" && event.aborted) {
        record.error ??= "Subagent run was aborted";
      }
      if (event.type === "tool_execution_start" || event.type === "tool_execution_end") {
        const { toolName: tool, toolCallId } = event;
        if (event.type === "tool_execution_start") {
          const target = toolTarget(tool, event.args);
          toolTargets.set(toolCallId, target);
          record.activity = addActivity(record.activity, {
            tool,
            target,
            at: Date.now(),
            state: "started",
          });
        } else {
          record.activity = addActivity(record.activity, {
            tool,
            target: toolTargets.get(toolCallId),
            at: Date.now(),
            state: event.isError ? "error" : "ok",
            ...toolOutcome(tool, event.result),
          });
          toolTargets.delete(toolCallId);
        }
        if (!storageFailed) {
          try {
            store.save(record);
          } catch (error) {
            stopForStorageError(error);
          }
        }
        notifyChanged();
        return;
      }
      if (event.type !== "message_end") return;
      const msg = event.message;
      if (msg.role !== "user" && msg.role !== "assistant" && msg.role !== "toolResult") return;
      const message = msg as Message;
      messages.push(message);
      if (message.role === "assistant") {
        record.usage.turns++;
        record.usage.input += message.usage.input;
        record.usage.output += message.usage.output;
        record.usage.cacheRead += message.usage.cacheRead;
        record.usage.cacheWrite += message.usage.cacheWrite;
        record.usage.cost += message.usage.cost.total;
        emit({
          type: "usage",
          entry: {
            kind: "subagent",
            provider: message.provider,
            model: message.model,
            usage: message.usage,
            note: `${record.id}#${record.attempt}`,
          },
        });
        if (!handle.stopStatus) {
          record.error =
            message.stopReason === "error" ? (message.errorMessage ?? "model error") : undefined;
        }
      }
      if (handle.stopStatus !== "failed") {
        try {
          store.appendMessage(record, message);
        } catch (error) {
          stopForStorageError(error);
        }
      }
      notifyChanged();
    };

    handle.done = runner(record, parent, controller.signal, onEvent)
      .catch((error) => {
        if (!handle.stopStatus) record.error = toError(error).message;
      })
      .then(() => finish(handle.stopStatus ?? (record.error ? "failed" : "completed")));
  }

  function lookup(
    ids: readonly string[],
    pinned?: ReadonlyMap<string, SubagentHandle>,
  ): { found: SubagentHandle[]; unknown: string[] } {
    const found: SubagentHandle[] = [];
    const unknown: string[] = [];
    for (const id of new Set(ids)) {
      const handle = pinned?.get(id) ?? syncHandle(id);
      if (handle) found.push(handle);
      else unknown.push(id);
    }
    return { found, unknown };
  }

  function snapshotOf(handle: SubagentHandle): SubagentSnapshot {
    const h = handle.record;
    const status = statusOf(handle);
    return {
      id: h.id,
      attempt: h.attempt,
      task: h.task,
      model: h.model,
      cwd: h.cwd,
      status,
      canRetry: canRetryStatus(status),
      isLocal: handle.messages !== undefined,
      startedAt: h.startedAt,
      finishedAt: h.finishedAt,
      elapsedSeconds: elapsedSecondsOf(h),
      error: h.error,
      usage: { ...h.usage },
      activity: h.activity,
      activeTool: status === "running" ? h.activity?.latest.tool : undefined,
    };
  }

  function buildReportBatch({ found, unknown }: ReturnType<typeof lookup>): SubagentReportBatch {
    const results: SubagentReport[] = found.map((handle) => {
      const { id, attempt, task, model, usage } = handle.record;
      const status = statusOf(handle);
      const canRetry = canRetryStatus(status);
      const error =
        status === "interrupted"
          ? "The previous Pi runtime ended before recording a result."
          : handle.record.error;
      const messages = status === "running" ? undefined : readHandleMessages(handle);
      const output = messages ? finalOutput(messages) : undefined;
      const activity =
        handle.record.activity ??
        (canRetry && messages ? activityFromMessages(messages) : undefined);
      return {
        id,
        attempt,
        task,
        model,
        status,
        canRetry,
        elapsedSeconds: elapsedSecondsOf(handle.record),
        output,
        error,
        usage: { ...usage },
        activity,
      };
    });
    const pendingIds = results.filter((r) => r.status === "running").map((r) => r.id);
    const isError = results.length === 0 && unknown.length > 0;
    notifyChanged();
    return { results, pendingIds, unknown, isError };
  }

  function waitForSignalOrChange(ms: number, signal?: AbortSignal): Promise<void> {
    if (signal?.aborted || ms <= 0) return Promise.resolve();
    return new Promise<void>((resolve) => {
      const done = () => {
        clearTimeout(timer);
        waiters.delete(done);
        signal?.removeEventListener("abort", done);
        resolve();
      };
      const timer = setTimeout(done, ms);
      timer.unref?.();
      waiters.add(done);
      signal?.addEventListener("abort", done, { once: true });
    });
  }

  return {
    sync(): void {
      if (closed) return;
      restoreAll();
      notifyChanged();
    },

    close(): Promise<void> {
      if (closing) return closing;
      closed = true;
      syncExternalTicker(false);
      const handles = [...active];
      for (const handle of handles) {
        handle.notifyRequested = false;
        stopHandle(handle, "aborted");
      }
      closing = Promise.all(handles.map((h) => h.done)).then(() => {
        wakeWaiters();
        observers.clear();
      });
      return closing;
    },

    create(
      specs: readonly SubagentSpec[],
      ctx: DispatchContext,
      opts?: { readonly notify?: boolean },
    ): SubagentCreateResult {
      const created: SubagentCreatedSummary[] = [];
      const failures: string[] = [];
      if (closed) {
        for (const spec of specs) {
          failures.push(
            `task ${JSON.stringify(spec.task.slice(0, 50))}: Subagent session is closed`,
          );
        }
        return { created, failures };
      }

      const catalogue = [...ctx.availableModels];
      const inherited = ctx.inheritedModel;
      const notify = Boolean(opts?.notify);

      for (const spec of specs) {
        let modelArg: string | undefined;
        let modelLabel: string;
        let thinking: ThinkingLevel | undefined;
        if (spec.model) {
          const resolved = resolveModel(catalogue, spec.model);
          if (!resolved.ok) {
            failures.push(`task ${JSON.stringify(spec.task.slice(0, 50))}: ${resolved.error}`);
            continue;
          }
          modelArg = resolved.model;
          modelLabel = resolved.model;
        } else {
          modelArg = inherited;
          modelLabel = inherited ? `inherit(${inherited})` : "inherit(default)";
          thinking = ctx.thinkingLevel;
        }

        try {
          let id: string;
          do {
            id = `sa-${randomBytes(6).toString("hex")}`;
          } while (registry.has(id) || !store.reserveId(id));
          const cwd = spec.cwd ? path.resolve(ctx.cwd, spec.cwd) : ctx.cwd;
          launch(
            {
              id,
              attempt: 1,
              task: spec.task,
              model: modelLabel,
              modelArg,
              thinking,
              cwd,
              status: "running",
              ownerPid: process.pid,
              usage: emptyUsage(),
              startedAt: Date.now(),
            },
            ctx,
            notify,
          );
          created.push({ id, model: modelLabel, task: spec.task, cwd });
        } catch (error) {
          failures.push(
            `task ${JSON.stringify(spec.task.slice(0, 50))}: ${toError(error).message}`,
          );
        }
      }

      notifyChanged();
      return { created, failures };
    },

    retry(
      ids: readonly string[],
      ctx: DispatchContext,
      opts?: { readonly notify?: boolean },
    ): SubagentRetryResult {
      const retried: { id: string; attempt: number }[] = [];
      const failures: string[] = [];
      const notify = Boolean(opts?.notify);

      for (const id of new Set(ids)) {
        try {
          if (closed) throw new Error("Subagent session is closed");
          const handle = syncHandle(id);
          if (!handle) throw new Error(`${id} is unknown`);
          const status = statusOf(handle);
          if (!canRetryStatus(status)) throw new Error(`${id} is ${status}`);
          const { task, model, modelArg, thinking, cwd, attempt } = handle.record;
          if (modelArg && !ctx.availableModels.includes(modelArg)) {
            throw new Error(`${id} cannot retry because ${modelArg} is unavailable`);
          }
          const nextAttempt = attempt + 1;
          launch(
            {
              id,
              attempt: nextAttempt,
              task,
              model,
              modelArg,
              thinking,
              cwd,
              status: "running",
              ownerPid: process.pid,
              startedAt: Date.now(),
              usage: emptyUsage(),
            },
            ctx,
            notify,
          );
          retried.push({ id, attempt: nextAttempt });
        } catch (error) {
          failures.push(toError(error).message);
        }
      }

      notifyChanged();
      return { retried, failures };
    },

    destroy(ids: readonly string[]): SubagentDestroyResult {
      const destroyed: string[] = [];
      const failures: string[] = [];

      for (const id of new Set(ids)) {
        try {
          const handle = syncHandle(id);
          if (!handle) throw new Error(`${id} is unknown`);
          if (statusOf(handle) === "running" && !handle.controller) {
            throw new Error(`${id} is still running outside this Pi runtime`);
          }
          store.save(
            {
              ...handle.record,
              attempt: handle.record.attempt + 1,
              status: "destroyed",
              ownerPid: undefined,
              finishedAt: Date.now(),
            },
            "reserve",
          );
          handle.notifyRequested = false;
          if (handle.controller) stopHandle(handle, "destroyed");
          registry.delete(id);
          destroyed.push(id);
        } catch (error) {
          failures.push(toError(error).message);
        }
      }

      notifyChanged();
      return { destroyed, failures };
    },

    inspect(ids: readonly string[]): SubagentReportBatch {
      return buildReportBatch(lookup(ids));
    },

    async wait(
      ids: readonly string[],
      waitOptions: SubagentWaitOptions = {},
    ): Promise<SubagentReportBatch> {
      const any = waitOptions.until === "any";
      const rawTimeout = waitOptions.timeoutMs ?? DEFAULT_WAIT_TIMEOUT_MS;
      const timeoutMs = Number.isFinite(rawTimeout)
        ? Math.max(0, rawTimeout)
        : DEFAULT_WAIT_TIMEOUT_MS;
      const deadline = performance.now() + timeoutMs;
      const signal = waitOptions.signal;

      let snapshot = lookup(ids);
      const initialCount = snapshot.found.length;
      // Destroy removes the ID immediately. An existing waiter keeps its handle
      // reference so it observes the attempt's terminal "destroyed" status once
      // the child runtime finishes disposing.
      const pinned = new Map(snapshot.found.filter((h) => h.done).map((h) => [h.record.id, h]));

      while (!signal?.aborted) {
        const remaining = deadline - performance.now();
        const pending = snapshot.found.filter((h) => statusOf(h) === "running");
        if (remaining <= 0 || pending.length === 0 || (any && pending.length < initialCount)) {
          break;
        }
        const hasForeignPending = pending.some((h) => !h.done);
        const stepMs = hasForeignPending ? Math.min(remaining, externalPollMs) : remaining;
        await waitForSignalOrChange(stepMs, signal);
        snapshot = lookup(ids, pinned);
      }

      return buildReportBatch(snapshot);
    },

    list(): SubagentSnapshot[] {
      return [...registry.values()]
        .sort((a, b) => b.record.startedAt - a.record.startedAt)
        .map(snapshotOf);
    },

    get(id: string): SubagentSnapshot | undefined {
      const handle = registry.get(id);
      return handle ? snapshotOf(handle) : undefined;
    },

    readMessages(id: string, attempt?: number): readonly Message[] {
      const handle = registry.get(id) ?? syncHandle(id);
      if (attempt !== undefined) {
        if (handle && handle.record.attempt === attempt && handle.messages) {
          return handle.messages;
        }
        return store.messages({ id, attempt });
      }
      if (!handle) return [];
      return readHandleMessages(handle);
    },

    subscribe(observer: SubagentObserver): () => void {
      if (closed) return () => {};
      observers.add(observer);
      return () => {
        observers.delete(observer);
      };
    },
  };
}
