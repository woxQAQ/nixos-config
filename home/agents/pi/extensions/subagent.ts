// Subagent — delegate work to background `pi` processes with isolated context.
//
// Tools (no slash commands by design):
//   subagent_create   Spawn one or more subagents in parallel; returns ids immediately.
//   subagent_wait     Block until the given subagents finish (or a timeout hits).
//   subagent_result   Read the current/final output of given subagents without blocking.
//   subagent_retry    Start another attempt for a failed or interrupted subagent.
//   subagent_destroy  Kill running subagents and remove them from the registry.
//
// Viewer: `/subagents` (or ctrl+shift+s) opens an interactive browser to
// inspect each subagent's status, usage, and full message transcript.
//
// Model selection: `model` is optional and inherits the dispatching session's
// model when omitted. A specified model is resolved against the available
// catalogue; unknown or ambiguous names are errors, never a silent fallback.
// The first create call of a session appends the available model list to its
// result so the model can resolve user mentions to full provider/id strings.
//
// Other extensions (cron) dispatch subagents through the event-bus contract in
// `lib/subagent-bus.ts`; each live attempt publishes its terminal state once.

import { type ChildProcess, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import type { Message } from "@earendil-works/pi-ai";
import {
  type KeybindingsManager,
  type ToolRenderers,
  type AgentToolResult,
  type ExtensionAPI,
  type ExtensionContext,
  type JsonAgentSessionEvent,
  type RpcCommand,
  type RpcExtensionUIRequest,
  type RpcExtensionUIResponse,
  type RpcResponse,
  type Theme,
} from "@earendil-works/pi-coding-agent";
import {
  type TuiMouseEvent,
  matchesKey,
  Text,
  truncateToWidth,
  type TUI,
  wrapTextWithAnsi,
} from "@earendil-works/pi-tui";
import { Type } from "typebox";
import {
  activityFromMessages,
  addActivity,
  describeActivity,
  toolOutcome,
  toolTarget,
} from "./lib/subagent-activity.ts";
import { SubagentTranscript } from "./lib/subagent-transcript.ts";
import { type SubagentAttempt, SubagentStore } from "./lib/subagent-store.ts";
import { availableModels, resolveModel } from "./lib/model-choice.ts";
import {
  SUBAGENT_FINISHED_CHANNEL,
  SUBAGENT_SERVICE_CHANNEL,
  type SubagentCreateResult,
  type SubagentCreatedSummary,
  type SubagentEndStatus,
  type SubagentFinishedEvent,
  type SubagentUsage,
  type SubagentService,
  type SubagentServiceReply,
  type SubagentSpec,
} from "./lib/subagent-bus.ts";

const MAX_TASKS_PER_CREATE = 8;
const OUTPUT_CAP_BYTES = 40 * 1024;
const KILL_GRACE_MS = 5000;
const DEFAULT_WAIT_TIMEOUT_MS = 120_000;

type Status = SubagentAttempt["status"] | "interrupted";

interface SubagentHandle {
  record: SubagentAttempt;
  /** Present for attempts launched in this runtime, including after they settle. */
  messages?: Message[];
  shutdown?: (signal?: "SIGTERM") => void;
  stopStatus?: SubagentEndStatus;
  done?: Promise<void>;
}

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

function statusOf({ record, messages }: SubagentHandle): Status {
  if (record.status !== "running" || messages) return record.status;
  return pidIsAlive(record.ownerPid) || pidIsAlive(record.childPid) ? "running" : "interrupted";
}

function canRetry(status: Status): boolean {
  return status === "failed" || status === "aborted" || status === "interrupted";
}

function formatTokens(count: number): string {
  if (count < 1000) return count.toString();
  if (count < 10000) return `${(count / 1000).toFixed(1)}k`;
  if (count < 1000000) return `${Math.round(count / 1000)}k`;
  return `${(count / 1000000).toFixed(1)}M`;
}

function formatUsage(usage: SubagentUsage): string {
  const parts: string[] = [];
  if (usage.turns) parts.push(`${usage.turns} turns`);
  if (usage.input) parts.push(`↑${formatTokens(usage.input)}`);
  if (usage.output) parts.push(`↓${formatTokens(usage.output)}`);
  if (usage.cost) parts.push(`$${usage.cost.toFixed(4)}`);
  return parts.join(" ");
}

function elapsedSeconds(record: SubagentAttempt): number {
  const end = record.finishedAt ?? Date.now();
  return Math.round((end - record.startedAt) / 1000);
}

/** Compact duration: 42s, 12m09s, 1h07m. */
function formatElapsed(totalSeconds: number): string {
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  if (minutes >= 60)
    return `${Math.floor(minutes / 60)}h${(minutes % 60).toString().padStart(2, "0")}m`;
  if (minutes > 0) return `${minutes}m${seconds.toString().padStart(2, "0")}s`;
  return `${seconds}s`;
}

/** "inherit(magpie/remote/codex/gpt-6.2-sol)" -> "gpt-6.2-sol". */
function shortModelLabel(model: string): string {
  const inner = /^inherit\((.+)\)$/.exec(model)?.[1] ?? model;
  return inner.split("/").pop() ?? inner;
}

/** Latest activity in the browser, derived from messages already received. */
function lastActivity(messages: Message[]): string {
  for (let i = messages.length - 1; i >= 0; i--) {
    const msg = messages[i];
    if (msg.role !== "assistant") continue;
    for (let j = msg.content.length - 1; j >= 0; j--) {
      const part = msg.content[j];
      if (part.type === "toolCall") return ` ↪ ${part.name}`;
    }
    return "";
  }
  return "";
}

/** One line per task in the browser. */
function browserLine(handle: SubagentHandle): string {
  const h = handle.record;
  const status = statusOf(handle);
  const time = status === "interrupted" ? "" : ` · ${formatElapsed(elapsedSeconds(h))}`;
  const stats = formatUsage(h.usage);
  const activity = status === "running" && handle.messages ? lastActivity(handle.messages) : "";
  const task = h.task.replace(/\s+/g, " ").trim();
  const preview = task.length > 48 ? `${task.slice(0, 48)}…` : task;
  const attempt = h.attempt > 1 ? ` #${h.attempt}` : "";
  return `${statusIcon(status)} ${h.id}${attempt} ${status} · ${shortModelLabel(h.model)}${time}${stats ? ` · ${stats}` : ""}${activity} · ${preview}`;
}

function finalOutput(messages: Message[]): string {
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

function truncate(text: string): string {
  if (Buffer.byteLength(text, "utf8") <= OUTPUT_CAP_BYTES) return text;
  let cut = text.slice(0, OUTPUT_CAP_BYTES);
  while (Buffer.byteLength(cut, "utf8") > OUTPUT_CAP_BYTES) cut = cut.slice(0, -1);
  return `${cut}\n\n[truncated; full output lives in tool details]`;
}

function statusIcon(status: Status): string {
  switch (status) {
    case "running":
      return "⏳";
    case "completed":
      return "✓";
    case "failed":
      return "✗";
    case "aborted":
    case "interrupted":
    case "destroyed":
      return "◼";
  }
}

function renderToolText(result: AgentToolResult<unknown>, theme: Theme): Text {
  const text = result.content.find((part) => part.type === "text");
  return new Text(theme.fg("toolOutput", text?.text ?? "(no output)"), 0, 0);
}

function renderOutcome(
  result: AgentToolResult<unknown>,
  { expanded }: { expanded: boolean },
  theme: Theme,
): Text {
  const details = result.details as
    | { results: { status: Status }[]; unknown: string[] }
    | undefined;
  if (expanded || !details) return renderToolText(result, theme);
  const counts = new Map<Status, number>();
  for (const { status } of details.results) counts.set(status, (counts.get(status) ?? 0) + 1);
  const labels = [...counts].map(([status, count]) => `${statusIcon(status)} ${count} ${status}`);
  if (details.unknown.length) labels.push(theme.fg("error", `${details.unknown.length} unknown`));
  return new Text(labels.join(" · ") || theme.fg("muted", "(nothing to report)"), 0, 0);
}

/** Spawn the pi binary the same way the current process was launched. */
function getPiInvocation(args: string[]): { command: string; args: string[] } {
  const currentScript = process.argv[1];
  const isBunVirtualScript =
    currentScript !== undefined &&
    (currentScript.startsWith("/$bunfs/root/") ||
      /^[A-Za-z]:[\\/]~BUN[\\/]root[\\/]/.test(currentScript));
  if (currentScript && !isBunVirtualScript && fs.existsSync(currentScript)) {
    return { command: process.execPath, args: [currentScript, ...args] };
  }
  const execName = path.basename(process.execPath).toLowerCase();
  if (!/^(node|bun)(\.exe)?$/.test(execName)) {
    return { command: process.execPath, args };
  }
  return { command: "pi", args };
}

// Each POSIX worker leads its own process group. Helpers can outlive the leader
// and can keep its output pipes open after the OS has reported its exit.
const useProcessGroups = process.platform !== "win32";

function superviseWorker(proc: ChildProcess): (signal?: "SIGTERM") => void {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let exited = false;
  const signalWorker = (signal: NodeJS.Signals) => {
    if (!proc.pid) return;
    if (useProcessGroups) {
      try {
        process.kill(-proc.pid, signal);
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "ESRCH") throw error;
      }
    } else if (!exited) {
      proc.kill(signal);
    }
  };

  proc.once("exit", () => {
    exited = true;
    clearTimeout(timer);
    signalWorker("SIGKILL");
    // Allow buffered output to drain even if a helper in another group holds a pipe.
    timer = setTimeout(() => {
      proc.stdout?.destroy();
      proc.stderr?.destroy();
    }, KILL_GRACE_MS);
  });
  proc.once("close", () => {
    exited = true;
    clearTimeout(timer);
  });

  return (signal) => {
    if (exited) return;
    if (proc.stdin?.writable) proc.stdin.end();
    if (signal) signalWorker(signal);
    timer ??= setTimeout(() => signalWorker("SIGKILL"), KILL_GRACE_MS);
  };
}

export default function (pi: ExtensionAPI) {
  const registry = new Map<string, SubagentHandle>();
  let store: SubagentStore | undefined;
  const active = new Set<SubagentHandle>();
  const notifyOnFinish = new Map<string, number>();
  const unsubscribeFinished = pi.events.on(SUBAGENT_FINISHED_CHANNEL, (data: unknown) => {
    const event = data as SubagentFinishedEvent;
    const attempt = notifyOnFinish.get(event.id);
    if (attempt === undefined || !lastCtx) return;
    notifyOnFinish.delete(event.id);
    const report = [event.error, event.output].filter(Boolean).join("\n\n");
    pi.sendMessage(
      {
        customType: "subagent-finished",
        content: `${event.id} attempt #${attempt} ${event.status}${report ? `\n\n${truncate(report)}` : ""}`,
        display: true,
        details: { id: event.id, attempt, status: event.status },
      },
      { triggerTurn: true, deliverAs: "followUp" },
    );
  });
  let lastCtx: ExtensionContext | undefined;
  /** Whether the available-model list has been injected into context this session. */
  let modelListInjected = false;

  /** Open viewers (list browser and detail overlays), notified when subagent state changes. */
  const viewers = new Set<{ onUpdate(): void }>();
  /** 1s ticker so elapsed time and activity stay fresh while agents run. */
  let ticker: ReturnType<typeof setInterval> | undefined;
  let displayedRunning: number | undefined;

  function syncHandle(id: string): SubagentHandle | undefined {
    const current = registry.get(id);
    if (!store || current?.shutdown) return current;
    const record = store.latest(id);
    if (!record || record.status === "destroyed") {
      registry.delete(id);
      return undefined;
    }
    if (
      current?.record.attempt === record.attempt &&
      (current.messages || current.record.status !== "running")
    )
      return current;
    const restored = { record };
    registry.set(id, restored);
    return restored;
  }

  function reportStorageError(error: unknown): void {
    const text = error instanceof Error ? error.message : String(error);
    if (lastCtx?.hasUI) lastCtx.ui.notify(text, "error");
    else console.error(text);
  }

  function restoreRegistry(): void {
    for (const id of store?.ids() ?? []) {
      try {
        syncHandle(id);
      } catch (error) {
        reportStorageError(error);
      }
    }
  }

  function readMessages(handle: SubagentHandle): Message[] {
    return handle.messages ?? store?.messages(handle.record) ?? [];
  }

  function ensureTicker(anyRunning: boolean): void {
    if (anyRunning && ticker === undefined) {
      ticker = setInterval(() => {
        for (const [id, handle] of registry) {
          if (handle.messages || handle.record.status !== "running") continue;
          try {
            syncHandle(id);
          } catch (error) {
            reportStorageError(error);
          }
        }
        refreshUi();
      }, 1000);
      ticker.unref?.();
    } else if (!anyRunning && ticker !== undefined) {
      clearInterval(ticker);
      ticker = undefined;
    }
  }

  function refreshUi(): void {
    const ctx = lastCtx;
    if (!ctx) return;
    const running = [...registry.values()].filter((h) => statusOf(h) === "running").length;
    ensureTicker(running > 0);
    for (const viewer of viewers) viewer.onUpdate();
    if (!ctx.hasUI || displayedRunning === running) return;
    displayedRunning = running;

    ctx.ui.setStatus(
      "subagent",
      running > 0
        ? `⚙ ${running} subagent${running === 1 ? "" : "s"} running · /subagents`
        : undefined,
    );
  }

  function stopHandle(handle: SubagentHandle, status: SubagentEndStatus): void {
    if (handle.stopStatus) return;
    handle.stopStatus = status;
    handle.shutdown?.("SIGTERM");
  }

  function launch(record: SubagentAttempt): void {
    // Persist the task and launch options before the child can take any action.
    store?.save(record, "reserve");
    const args: string[] = ["--mode", "rpc", "--no-session"];
    if (record.modelArg) args.push("--model", record.modelArg);
    if (record.thinking) args.push("--thinking", record.thinking);

    const messages: Message[] = [];
    let resolveDone!: () => void;
    const done = new Promise<void>((resolve) => {
      resolveDone = resolve;
    });
    const handle: SubagentHandle = { record, messages, done };
    registry.set(record.id, handle);
    active.add(handle);
    let storageFailed = false;

    const finish = (status: SubagentEndStatus) => {
      record.status = status;
      record.finishedAt = Date.now();
      delete record.ownerPid;
      delete record.childPid;
      delete handle.shutdown;
      active.delete(handle);
      try {
        if (store) {
          store.save(record);
          if (!storageFailed) delete handle.messages;
        }
      } catch (error) {
        reportStorageError(error);
      }
      resolveDone();
      if (!lastCtx) return;
      const event: SubagentFinishedEvent = {
        id: record.id,
        task: record.task,
        status,
        output: finalOutput(messages),
        error: record.error,
        usage: record.usage,
        startedAt: record.startedAt,
        finishedAt: record.finishedAt,
      };
      pi.events.emit(SUBAGENT_FINISHED_CHANNEL, event);
      refreshUi();
    };

    const invocation = getPiInvocation(args);
    let proc: ChildProcess;
    try {
      proc = spawn(invocation.command, invocation.args, {
        cwd: record.cwd,
        shell: false,
        detached: useProcessGroups,
        stdio: ["pipe", "pipe", "pipe"],
      });
    } catch (error) {
      record.error = error instanceof Error ? error.message : String(error);
      queueMicrotask(() => finish("failed"));
      return;
    }
    const shutdown = superviseWorker(proc);
    handle.shutdown = shutdown;

    const stopForStorageError = (error: unknown) => {
      storageFailed = true;
      record.error = `Could not save ${record.id}: ${error instanceof Error ? error.message : String(error)}`;
      stopHandle(handle, "failed");
    };
    if (proc.pid && store) {
      record.childPid = proc.pid;
      try {
        store.save(record);
      } catch (error) {
        stopForStorageError(error);
      }
    }

    const send = (command: RpcCommand | RpcExtensionUIResponse) => {
      if (proc.stdin?.writable) proc.stdin.write(`${JSON.stringify(command)}\n`);
    };
    const toolTargets = new Map<string, string | undefined>();
    let buffer = "";
    let settled = false;
    const processLine = (line: string) => {
      if (!line.trim()) return;
      let event: JsonAgentSessionEvent | RpcResponse | RpcExtensionUIRequest;
      try {
        event = JSON.parse(line) as typeof event;
      } catch {
        return;
      }
      if (!event || typeof event !== "object") return;
      if (event.type === "extension_ui_request") {
        // A background worker has no user to answer dialogs.
        if (["select", "confirm", "input", "editor"].includes(event.method)) {
          send({ type: "extension_ui_response", id: event.id, cancelled: true });
        }
        return;
      }
      if (event.type === "agent_settled") {
        settled = true;
        if (event.aborted) record.error ??= "Subagent run was aborted";
        shutdown();
        return;
      }
      if (event.type === "response" && event.id === "task" && event.command === "prompt") {
        if (event.success && event.data.disposition !== "handled") return;
        record.error ??= event.success
          ? "An extension handled the subagent prompt before it reached the model"
          : event.error;
        shutdown();
        return;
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
            store?.save(record);
          } catch (error) {
            stopForStorageError(error);
          }
        }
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
        if (!handle.stopStatus) {
          record.error =
            message.stopReason === "error" ? (message.errorMessage ?? "model error") : undefined;
        }
      }
      if (handle.stopStatus !== "failed") {
        try {
          store?.appendMessage(record, message);
        } catch (error) {
          stopForStorageError(error);
        }
      }
      refreshUi();
    };

    proc.stdout?.setEncoding("utf8").on("data", (data: string) => {
      buffer += data;
      const lines = buffer.split("\n");
      buffer = lines.pop() ?? "";
      for (const line of lines) processLine(line);
    });
    proc.stdout?.once("end", () => shutdown());
    proc.stderr?.setEncoding("utf8").on("data", (data: string) => {
      record.stderr = (record.stderr + data).slice(-OUTPUT_CAP_BYTES);
    });
    proc.on("error", (error) => {
      record.error ??= `spawn failed: ${error.message}`;
    });
    proc.on("close", (code, signal) => {
      if (buffer.trim()) processLine(buffer);
      if (handle.stopStatus) {
        finish(handle.stopStatus);
        return;
      }
      if (signal || code !== 0) {
        const stderr = record.stderr.trim().slice(0, 200);
        record.error ??= signal
          ? `terminated by signal ${signal}`
          : `exited with code ${code}${stderr ? `: ${stderr}` : ""}`;
      }
      if (!settled) record.error ??= "Subagent exited before the run settled";
      finish(record.error ? "failed" : "completed");
    });

    // Losing the parent also closes stdin and requests an orderly RPC shutdown.
    proc.stdin?.on("error", (error) => {
      if ((error as NodeJS.ErrnoException).code !== "EPIPE") record.error ??= error.message;
    });
    if (!handle.stopStatus) send({ type: "prompt", id: "task", message: `Task: ${record.task}` });
  }

  /**
   * Spawn one subagent per spec and register it. Shared by the subagent tools
   * and by other extensions asking for subagents over the event bus.
   * Per-spec failures are reported; nothing falls back to another model.
   */
  function createSubagents(specs: SubagentSpec[], ctx: ExtensionContext): SubagentCreateResult {
    const catalogue = availableModels(ctx);
    const inherited = ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : undefined;
    const created: SubagentCreatedSummary[] = [];
    const failures: string[] = [];

    for (const spec of specs) {
      let modelArg: string | undefined;
      let modelLabel: string;
      let thinking: string | undefined;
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
        } while (registry.has(id) || (store && !store.reserveId(id)));
        const cwd = spec.cwd ? path.resolve(ctx.cwd, spec.cwd) : ctx.cwd;
        launch({
          id,
          attempt: 1,
          task: spec.task,
          model: modelLabel,
          modelArg,
          thinking,
          cwd,
          status: "running",
          ownerPid: process.pid,
          stderr: "",
          usage: emptyUsage(),
          startedAt: Date.now(),
        });
        created.push({ id, model: modelLabel, task: spec.task, cwd });
      } catch (error) {
        failures.push(
          `task ${JSON.stringify(spec.task.slice(0, 50))}: ${error instanceof Error ? error.message : String(error)}`,
        );
      }
    }
    refreshUi();
    return { created, failures };
  }

  // Other extensions cannot share our module state (each extension is loaded
  // through its own jiti registry), so they request this service over the
  // shared event bus. The reply is synchronous; see `lib/subagent-bus.ts`.
  pi.events.on(SUBAGENT_SERVICE_CHANNEL, (data: unknown) => {
    const reply = data as SubagentServiceReply | undefined;
    if (typeof reply !== "function") return;
    const service: SubagentService = {
      create: (specs, ctx) => {
        lastCtx = ctx;
        return createSubagents(specs, ctx);
      },
    };
    reply(service);
  });

  function lookup(
    ids: string[],
    local?: Map<string, SubagentHandle>,
  ): { found: SubagentHandle[]; unknown: string[] } {
    const found: SubagentHandle[] = [];
    const unknown: string[] = [];
    for (const id of new Set(ids)) {
      const handle = local?.get(id) ?? syncHandle(id);
      if (handle) found.push(handle);
      else unknown.push(id);
    }
    return { found, unknown };
  }

  function retrySubagent(id: string): number {
    const handle = syncHandle(id);
    if (!handle) throw new Error(`${id} is unknown`);
    const status = statusOf(handle);
    if (!canRetry(status)) throw new Error(`${id} is ${status}`);
    const { task, model, modelArg, thinking, cwd, attempt } = handle.record;
    if (modelArg && lastCtx && !availableModels(lastCtx).includes(modelArg)) {
      throw new Error(`${id} cannot retry because ${modelArg} is unavailable`);
    }
    launch({
      id,
      attempt: attempt + 1,
      task,
      model,
      modelArg,
      thinking,
      cwd,
      status: "running",
      ownerPid: process.pid,
      startedAt: Date.now(),
      stderr: "",
      usage: emptyUsage(),
    });
    refreshUi();
    return attempt + 1;
  }

  function destroySubagent(id: string): void {
    const handle = syncHandle(id);
    if (!handle) throw new Error(`${id} is unknown`);
    if (statusOf(handle) === "running" && !handle.shutdown) {
      throw new Error(`${id} is still running outside this Pi runtime`);
    }
    store?.save(
      {
        ...handle.record,
        attempt: handle.record.attempt + 1,
        status: "destroyed",
        ownerPid: undefined,
        childPid: undefined,
        finishedAt: Date.now(),
      },
      "reserve",
    );
    if (handle.shutdown) stopHandle(handle, "destroyed");
    registry.delete(id);
    refreshUi();
  }

  function collectResults({ found, unknown }: ReturnType<typeof lookup>, until?: "all" | "any") {
    const reports: { id: string; attempt: number; status: Status; report: string }[] = [];
    const lines: string[] = [];
    if (unknown.length) lines.push(`Unknown subagent id(s): ${unknown.join(", ")}.`);
    const results = found.map((handle) => {
      const { id, attempt, model, stderr, usage } = handle.record;
      const status = statusOf(handle);
      const elapsed = status === "interrupted" ? "" : ` ${elapsedSeconds(handle.record)}s`;
      const stats = formatUsage(usage);
      const error =
        status === "interrupted"
          ? "The previous Pi runtime ended before recording a result."
          : handle.record.error;
      const messages = status === "running" ? undefined : readMessages(handle);
      const output = messages && finalOutput(messages);
      const activity =
        handle.record.activity ??
        (canRetry(status) && messages ? activityFromMessages(messages) : undefined);
      let text = `${statusIcon(status)} ${id} attempt #${attempt} [${model}] ${status}${elapsed}${stats ? ` · ${stats}` : ""}`;
      if (error) text += `\nError: ${error}`;
      if (activity && (status === "running" || canRetry(status))) {
        text += `\nLatest tool activity: ${describeActivity(activity.latest)}`;
        if (canRetry(status)) {
          for (const [label, recent] of [
            ["Recent writes/edits", activity.writes],
            ["Recent commands", activity.commands],
          ] as const) {
            if (recent.length)
              text += `\n${label}:\n${recent.map((entry) => `- ${describeActivity(entry)}`).join("\n")}`;
          }
        }
      }
      if (canRetry(status)) text += "\nUse subagent_retry to start a new attempt.";
      if (status !== "running") {
        const label = status === "completed" ? "" : "Partial output:\n";
        text += `\n\n${label}${truncate(output || stderr.trim() || "(no output)")}`;
      }
      lines.push(text);
      if (until === "any") reports.push({ id, attempt, status, report: text });
      return { id, attempt, status, output, error, usage, activity };
    });
    const pendingIds = results
      .filter((result) => result.status === "running")
      .map((result) => result.id);
    if (until === "any") lines.push(`pendingIds: ${JSON.stringify(pendingIds)}`);
    const text = lines.join("\n\n") || "(nothing to report)";
    const isError = results.length === 0 && unknown.length > 0;
    refreshUi();
    return {
      content: [{ type: "text" as const, text }],
      structuredContent:
        !until || isError
          ? undefined
          : until === "any"
            ? { results: reports, pendingIds, unknown }
            : text,
      details: { results, pendingIds, unknown, isError },
    };
  }

  function markErrorResult(details: unknown): { isError: true } | undefined {
    return (details as { isError?: boolean } | undefined)?.isError ? { isError: true } : undefined;
  }

  pi.on("session_start", async (_event, ctx) => {
    lastCtx = ctx;
    modelListInjected = false;
    displayedRunning = undefined;
    registry.clear();
    const sessionFile = ctx.sessionManager.getSessionFile();
    store = sessionFile ? new SubagentStore(sessionFile) : undefined;
    restoreRegistry();
    refreshUi();
  });

  pi.on("session_shutdown", async () => {
    notifyOnFinish.clear();
    unsubscribeFinished();
    lastCtx?.ui.setStatus("subagent", undefined);
    lastCtx = undefined;
    ensureTicker(false);
    const handles = [...active];
    for (const handle of handles) stopHandle(handle, "aborted");
    await Promise.all(handles.map((handle) => handle.done));
  });

  pi.on("tool_result", (event) => {
    if (!event.toolName.startsWith("subagent_")) return;
    return markErrorResult(event.details);
  });

  const NotifyParam = Type.Optional(
    Type.Boolean({
      description: "Send one follow-up to this session when each requested attempt finishes.",
    }),
  );

  const ModelParam = Type.Optional(
    Type.String({
      description:
        'Full "provider/id" (e.g. "anthropic/claude-sonnet-4-5"). Omit to inherit the current session model. Unknown or ambiguous names are an error — never silently fall back.',
    }),
  );

  pi.registerTool({
    name: "subagent_create",
    label: "Subagent Create",
    description: [
      "Spawn background subagents (isolated `pi` processes) and return their ids immediately.",
      "Pass several tasks to run them in parallel.",
      "Use subagent_wait or subagent_result to follow up. Use subagent_retry to retry a failed or interrupted task.",
    ].join(" "),
    parameters: Type.Object({
      notify: NotifyParam,
      tasks: Type.Array(
        Type.Object({
          task: Type.String({ description: "Self-contained task for the subagent" }),
          model: ModelParam,
          cwd: Type.Optional(
            Type.String({ description: "Working directory; defaults to the session cwd" }),
          ),
        }),
        { description: `Tasks to run in parallel (max ${MAX_TASKS_PER_CREATE})`, minItems: 1 },
      ),
    }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (params.tasks.length > MAX_TASKS_PER_CREATE) {
        return {
          content: [
            {
              type: "text",
              text: `Too many tasks (${params.tasks.length}); max is ${MAX_TASKS_PER_CREATE} per call.`,
            },
          ],
          details: { created: [], isError: true },
        };
      }

      const { created, failures } = createSubagents(params.tasks, ctx);

      const lines: string[] = [];
      if (created.length > 0) {
        lines.push(`Created ${created.length} subagent(s), running in background:`);
        for (const h of created) {
          lines.push(`- ${h.id} [${h.model}] ${h.task.split("\n")[0].slice(0, 80)}`);
        }
        if (params.notify) {
          for (const { id } of created) notifyOnFinish.set(id, 1);
          lines.push("You will receive a follow-up for each finished attempt.");
        } else lines.push("Use subagent_wait or subagent_result with these ids.");
      }
      if (failures.length > 0) {
        lines.push("", "Failed to create:", ...failures.map((f) => `- ${f}`));
      }
      if (!modelListInjected) {
        modelListInjected = true;
        lines.push(
          "",
          "Available models (resolve user-mentioned names against this list and pass the full provider/id):",
          ...availableModels(ctx),
        );
      }

      return {
        content: [{ type: "text", text: lines.join("\n") }],
        details: {
          created: created.map((h) => ({ id: h.id, model: h.model, task: h.task })),
          failures,
          isError: created.length === 0 && failures.length > 0,
        },
      };
    },

    renderCall(args, theme, { expanded }) {
      let text =
        theme.fg("toolTitle", theme.bold("subagent_create ")) +
        theme.fg("accent", `${args.tasks?.length ?? 0} task(s)`);
      if (expanded) {
        for (const task of args.tasks ?? []) {
          const model = task.model ? ` [${task.model}]` : "";
          text += `\n  ${theme.fg("dim", `${task.task}${model}`)}`;
        }
      }
      return new Text(text, 0, 0);
    },

    renderResult(result, { expanded }, theme) {
      const details = result.details as
        | { created: { id: string }[]; failures?: string[] }
        | undefined;
      if (expanded || !details?.failures) return renderToolText(result, theme);
      const parts: string[] = [];
      if (details.created.length)
        parts.push(theme.fg("success", details.created.map(({ id }) => id).join(", ")));
      if (details.failures.length)
        parts.push(theme.fg("error", `${details.failures.length} failed to start`));
      return new Text(parts.join(" · ") || theme.fg("muted", "(nothing created)"), 0, 0);
    },
  });

  const IdsParam = Type.Array(
    Type.String({ description: "Subagent ID returned by subagent_create" }),
    {
      minItems: 1,
    },
  );

  pi.registerTool({
    name: "subagent_retry",
    label: "Subagent Retry",
    description:
      "Explicitly start a fresh attempt for a failed, aborted, or interrupted subagent. Keeps the task ID, original prompt, working directory, and launch options. Works after resuming a saved session.",
    parameters: Type.Object({ ids: IdsParam, notify: NotifyParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const retried: { id: string; attempt: number }[] = [];
      const failures: string[] = [];
      for (const id of new Set(params.ids)) {
        try {
          const attempt = retrySubagent(id);
          if (params.notify) notifyOnFinish.set(id, attempt);
          retried.push({ id, attempt });
        } catch (error) {
          failures.push(error instanceof Error ? error.message : String(error));
        }
      }
      const lines = retried.map(({ id, attempt }) => `${id} started attempt #${attempt}`);
      lines.push(...failures);
      return {
        content: [{ type: "text", text: lines.join("\n") }],
        details: { retried, failures, isError: retried.length === 0 },
      };
    },
  });

  pi.registerTool({
    name: "subagent_wait",
    label: "Subagent Wait",
    description:
      "Wait for all requested tasks (default) or set until='any' to return when one finishes. In codemode, 'any' returns reports and pendingIds for the next wait. Timeout returns current progress.",
    parameters: Type.Object({
      ids: IdsParam,
      until: Type.Optional(Type.Union([Type.Literal("any"), Type.Literal("all")])),
      timeout_ms: Type.Optional(
        Type.Number({ description: `Max wait in ms. Default ${DEFAULT_WAIT_TIMEOUT_MS}.` }),
      ),
    }),

    outputSchema: Type.Union([
      Type.String(),
      Type.Object({
        results: Type.Array(
          Type.Object({
            id: Type.String(),
            attempt: Type.Number(),
            status: Type.String(),
            report: Type.String(),
          }),
        ),
        pendingIds: Type.Array(Type.String()),
        unknown: Type.Array(Type.String()),
      }),
    ]),
    async execute(_toolCallId, params, signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const any = params.until === "any";
      let snapshot = lookup(params.ids);
      const initialCount = snapshot.found.length;
      // Destroy removes the ID immediately. An existing waiter still owns a
      // reference to its attempt and can observe its actual terminal status.
      const local = new Map(snapshot.found.filter((h) => h.done).map((h) => [h.record.id, h]));
      const deadline = performance.now() + (params.timeout_ms ?? DEFAULT_WAIT_TIMEOUT_MS);
      while (!signal?.aborted) {
        const remaining = deadline - performance.now();
        const pending = snapshot.found.filter((h) => statusOf(h) === "running").length;
        if (remaining <= 0 || !pending || (any && pending < initialCount)) break;
        try {
          await delay(Math.min(remaining, 200), undefined, { signal });
        } catch (error) {
          if (!signal?.aborted) throw error;
        }
        snapshot = lookup(params.ids, local);
      }
      return collectResults(snapshot, params.until ?? "all");
    },

    renderCall(args, theme) {
      const timeout = args.timeout_ms ? ` ${Math.round(args.timeout_ms / 1000)}s` : "";
      return new Text(
        theme.fg("toolTitle", theme.bold("subagent_wait ")) +
          theme.fg("accent", (args.ids ?? []).join(", ")) +
          theme.fg("muted", timeout),
        0,
        0,
      );
    },

    renderResult: renderOutcome,
  });

  pi.registerTool({
    name: "subagent_result",
    label: "Subagent Result",
    description:
      "Read the current state and output of the given subagents without blocking. Finished subagents return their final output; running ones return progress only.",
    parameters: Type.Object({ ids: IdsParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      return collectResults(lookup(params.ids));
    },

    renderCall(args, theme) {
      return new Text(
        theme.fg("toolTitle", theme.bold("subagent_result ")) +
          theme.fg("accent", (args.ids ?? []).join(", ")),
        0,
        0,
      );
    },

    renderResult: renderOutcome,
  });

  pi.registerTool({
    name: "subagent_destroy",
    label: "Subagent Destroy",
    description:
      "Kill the given subagents (SIGTERM, then SIGKILL) and remove them from the registry. Ids become invalid afterwards.",
    parameters: Type.Object({ ids: IdsParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const destroyed: string[] = [];
      const failures: string[] = [];
      for (const id of new Set(params.ids)) {
        try {
          destroySubagent(id);
          destroyed.push(id);
        } catch (error) {
          failures.push(error instanceof Error ? error.message : String(error));
        }
      }
      const lines = destroyed.map((id) => `◼ ${id} destroyed`);
      lines.push(...failures);
      return {
        content: [{ type: "text", text: lines.join("\n") }],
        details: { destroyed, failures, isError: destroyed.length === 0 },
      };
    },

    renderCall(args, theme) {
      return new Text(
        theme.fg("toolTitle", theme.bold("subagent_destroy ")) +
          theme.fg("warning", (args.ids ?? []).join(", ")),
        0,
        0,
      );
    },

    renderResult: (result, _options, theme) => renderToolText(result, theme),
  });

  // ---------------------------------------------------------------------------
  // Interactive browser: `/subagents` or ctrl+shift+s.
  // Enter opens the selected attempt's transcript in a full-screen overlay.
  // ---------------------------------------------------------------------------

  // Pi exposes renderer resolution as middleware. Remember the presentation it
  // supplies when a tool is drawn in this session, including extension tools.
  const toolRenderers = new Map<string, ToolRenderers>();
  pi.registerToolRenderer((name, next) => {
    const renderer = next();
    if (renderer) toolRenderers.set(name, renderer);
    return renderer;
  });

  class SubagentBrowser {
    private selectedId?: string;
    private error?: string;

    constructor(
      private tui: TUI,
      private theme: Theme,
      private openDetail: (handle: SubagentHandle) => void,
      private done: () => void,
    ) {}

    /** Called by the ticker while the browser is open. */
    onUpdate(): void {
      this.tui.requestRender();
    }

    invalidate(): void {}

    private handles(): SubagentHandle[] {
      return [...registry.values()].sort((a, b) => b.record.startedAt - a.record.startedAt);
    }

    private selectedIndex(handles: SubagentHandle[]): number {
      return Math.max(
        0,
        handles.findIndex(({ record }) => record.id === this.selectedId),
      );
    }

    handleInput(data: string): void {
      if (matchesKey(data, "escape") || data === "q") {
        this.done();
        return;
      }
      const handles = this.handles();
      if (handles.length === 0) return;
      const selected = this.selectedIndex(handles);
      const handle = handles[selected];
      const { id } = handle.record;
      this.selectedId = id;
      this.error = undefined;
      if (matchesKey(data, "up") || data === "k") {
        this.selectedId = handles[(selected - 1 + handles.length) % handles.length].record.id;
      } else if (matchesKey(data, "down") || data === "j") {
        this.selectedId = handles[(selected + 1) % handles.length].record.id;
      } else if (matchesKey(data, "return") || matchesKey(data, "enter")) {
        this.openDetail(handle);
        return;
      } else if (data === "d" || data === "r") {
        try {
          if (data === "r") {
            retrySubagent(id);
          } else {
            destroySubagent(id);
            this.selectedId = (handles[selected + 1] ?? handles[selected - 1])?.record.id;
          }
        } catch (error) {
          this.error = error instanceof Error ? error.message : String(error);
        }
      } else {
        return;
      }
      this.tui.requestRender();
    }

    render(width: number): string[] {
      const th = this.theme;
      const handles = this.handles();
      const lines: string[] = [
        th.fg("accent", th.bold("Subagents")) + th.fg("dim", `  ${handles.length} total`),
      ];
      if (handles.length === 0) {
        lines.push(th.fg("muted", "  (none yet)"));
      }
      const selected = this.selectedIndex(handles);
      const page = Math.max(1, this.tui.terminal.rows - 6);
      const start = Math.max(0, Math.min(selected - Math.floor(page / 2), handles.length - page));
      for (const [index, handle] of handles.slice(start, start + page).entries()) {
        const cursor = start + index === selected ? th.fg("accent", "▸ ") : "  ";
        lines.push(cursor + browserLine(handle));
      }
      if (this.error) lines.push(th.fg("error", this.error.split("\n")[0]));
      const retry = handles[selected] && canRetry(statusOf(handles[selected])) ? " · r retry" : "";
      lines.push("", th.fg("dim", `↑/↓ move · enter details${retry} · d destroy · esc close`));
      return lines.map((l) => truncateToWidth(l, width));
    }
  }

  class SubagentDetail {
    private scroll = 0;
    private follow = true;
    private page = 1;
    private width = 0;
    private bodyTop = 0;
    private lines: readonly string[] = [];
    private blockStarts: number[] = [];
    private loadedRecord?: SubagentAttempt;
    private transcriptError?: string;

    constructor(
      private handle: SubagentHandle,
      private tui: TUI,
      private theme: Theme,
      private keys: KeybindingsManager,
      private transcript: SubagentTranscript,
      private done: () => void,
    ) {}

    onUpdate(): void {
      this.tui.requestRender();
    }

    invalidate(): void {
      this.transcript.invalidate();
    }

    private scrollBy(delta: number): void {
      const end = Math.max(0, this.lines.length - this.page);
      this.scroll = Math.max(0, Math.min(end, this.scroll + delta));
      this.follow = delta > 0 && this.scroll === end;
    }

    handleMouse(event: TuiMouseEvent) {
      if (event.type === "wheel" && event.wheelDelta) {
        this.scrollBy(event.wheelDelta);
        return { handled: true };
      }
      const row = event.y - this.bodyTop;
      if (row < 0 || row >= this.page || event.x < 1 || event.x > this.width) return;
      return this.transcript.handleMouse({
        ...event,
        x: event.x - 1,
        y: this.scroll + row,
        width: this.width,
        height: this.lines.length,
      });
    }

    handleInput(data: string): void {
      if (matchesKey(data, "escape") || matchesKey(data, "backspace") || data === "q") {
        this.done();
        return;
      }
      if (data === "v") {
        this.transcript.toggleTools();
        this.transcript.setThinkingHidden(!this.transcript.expanded);
      } else if (this.keys.matches(data, "app.tools.expand")) {
        this.transcript.toggleTools();
      } else if (this.keys.matches(data, "app.thinking.toggle")) {
        this.transcript.setThinkingHidden();
      } else if (matchesKey(data, "end") || data === "G") {
        this.follow = true;
      } else if (matchesKey(data, "home") || data === "g") {
        this.scroll = 0;
        this.follow = false;
      } else if (matchesKey(data, "up") || data === "k") {
        this.scrollBy(-1);
      } else if (matchesKey(data, "pageUp") || data === "b") {
        this.scrollBy(-this.page);
      } else if (matchesKey(data, "down") || data === "j") {
        this.scrollBy(1);
      } else if (matchesKey(data, "pageDown") || data === " ") {
        this.scrollBy(this.page);
      } else return;
      this.tui.requestRender();
    }

    render(width: number): string[] {
      const th = this.theme;
      const rows = Math.max(1, this.tui.terminal.rows);
      const inner = Math.max(1, width - 2);
      const current = registry.get(this.handle.record.id);
      if (current?.record.attempt === this.handle.record.attempt) this.handle = current;
      const h = this.handle.record;
      const status = statusOf(this.handle);

      if (this.handle.messages) {
        this.transcript.sync(this.handle.messages);
      } else if (this.loadedRecord !== h) {
        this.loadedRecord = h;
        try {
          this.transcript.sync(readMessages(this.handle));
          this.transcriptError = undefined;
        } catch (error) {
          this.transcriptError = error instanceof Error ? error.message : String(error);
        }
      }
      const lines = this.transcript.render(inner);
      if (lines !== this.lines || this.width !== inner) {
        const anchor = this.blockStarts.findLastIndex((start) => start <= this.scroll);
        const offset = this.scroll - (this.blockStarts[anchor] ?? 0);
        let start = 0;
        this.blockStarts = this.transcript.children.map((block) => {
          const top = start;
          start += block.render(inner).length;
          return top;
        });
        if (anchor >= 0) {
          const next = this.blockStarts[anchor + 1] ?? lines.length;
          this.scroll = Math.max(
            this.blockStarts[anchor],
            Math.min(next - 1, this.blockStarts[anchor] + offset),
          );
        }
        this.lines = lines;
        this.width = inner;
      }

      const duration = status === "interrupted" ? undefined : formatElapsed(elapsedSeconds(h));
      const stats = [duration, formatUsage(h.usage)].filter(Boolean).join(" · ");
      const header = [
        th.fg("accent", th.bold(h.id)) + `  attempt #${h.attempt} · ${status} · ${h.model}`,
        ...(stats ? [th.fg("muted", stats)] : []),
        th.fg("muted", h.task.replace(/\s+/g, " ").trim()),
        th.fg("border", "─".repeat(inner)),
      ];
      const error = this.transcriptError ?? h.error;
      if (error) header.splice(1, 0, th.fg("error", error.split("\n")[0]));
      const help = `esc back · v ${this.transcript.expanded ? "collapse" : "expand"} · ↑↓ scroll · space/b page · g/G top/end`;
      const helpLines = wrapTextWithAnsi(help, inner);
      // On short terminals reserve a body row before optional metadata and hints.
      const hints = rows >= 5 ? helpLines.slice(0, Math.min(helpLines.length, rows - 4)) : [];
      header.length = Math.min(header.length, Math.max(0, rows - hints.length - 2));
      this.bodyTop = header.length;
      this.page = Math.max(1, rows - header.length - hints.length - 1);
      const end = Math.max(0, this.lines.length - this.page);
      this.scroll = this.follow ? end : Math.min(this.scroll, end);
      const body = this.lines.slice(this.scroll, this.scroll + this.page);
      if (!body.length) body.push(th.fg("muted", "(no messages yet)"));
      while (body.length < this.page) body.push("");
      const position = this.lines.length
        ? `${this.scroll + 1}–${Math.min(this.scroll + this.page, this.lines.length)}/${this.lines.length}`
        : "0 lines";
      const footer = th.fg(
        "muted",
        position + (status === "running" && this.follow ? " · following" : ""),
      );
      return [...header, ...body, footer, ...hints.map((line) => th.fg("muted", line))]
        .slice(0, rows)
        .map((line) => truncateToWidth(" " + truncateToWidth(line, inner), width));
    }
  }

  /** Open the transcript of one subagent in a floating overlay above the list. */
  function openDetailView(ctx: ExtensionContext, handle: SubagentHandle): void {
    let detail: SubagentDetail | undefined;
    const settled = ctx.ui.custom<undefined>(
      (tui, theme, keys, done) => {
        const transcript = new SubagentTranscript(
          tui,
          handle.record.cwd,
          pi.getSettings(),
          toolRenderers,
          ctx.ui.getToolsExpanded(),
        );
        detail = new SubagentDetail(handle, tui, theme, keys, transcript, () => done(undefined));
        viewers.add(detail);
        return detail;
      },
      {
        overlay: true,
        overlayOptions: {
          anchor: "center",
          width: "100%",
          maxHeight: "100%",
        },
      },
    );
    const cleanup = () => {
      if (detail) viewers.delete(detail);
    };
    void settled.then(cleanup, cleanup);
  }

  async function showBrowser(ctx: ExtensionContext): Promise<void> {
    if (ctx.mode !== "tui") return;
    lastCtx = ctx;
    restoreRegistry();
    refreshUi();
    let browser: SubagentBrowser | undefined;
    try {
      await ctx.ui.custom<undefined>((tui, theme, _keybindings, done) => {
        browser = new SubagentBrowser(
          tui,
          theme,
          (handle) => openDetailView(ctx, handle),
          () => done(undefined),
        );
        viewers.add(browser);
        return browser;
      });
    } finally {
      if (browser) viewers.delete(browser);
    }
  }

  pi.registerCommand("subagents", {
    description: "Browse subagents and inspect their transcripts",
    handler: async (_args, ctx) => {
      await showBrowser(ctx);
    },
  });

  pi.registerShortcut("ctrl+shift+s", {
    description: "Browse subagents",
    handler: async (ctx) => {
      await showBrowser(ctx);
    },
  });
}
