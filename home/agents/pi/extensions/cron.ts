// Cron — repeat a prompt through a background subagent on a schedule.
//
// Commands:
//   /cron <schedule> [<model>] <prompt>   start a job
//   /cron                                list jobs
//   /cron stop [<id>...]                 stop one job (or all) after its current run
//
// Tools (so the orchestrating agent can steer the loop it started):
//   cron_create   Start a job from a schedule and a prompt.
//   cron_list     Jobs, their schedules, iteration counts, last result, and next tick.
//   cron_stop     End jobs; an iteration already running is allowed to finish.
//   cron_update   Change a job's prompt, schedule, or model for later iterations.
//
// A schedule is either a fixed interval ("30m", "1h30m") or a five-field cron
// expression ("0 18-23,0-9 * * *") read against local time. The two differ in
// where their first iteration lands: an interval counts from creation and fires
// immediately, a cron expression is wall-clock and waits for its next match.
//
// Division of labour: every tick dispatches a subagent (through the subagent
// extension's event-bus service) that advances the work, and the subagent's
// report is handed back to the main agent as a message. The main agent
// orchestrates and validates: it accepts the result and stops the loop, steers
// the next iteration, or lets it run again.
//
// Scheduling is fixed-rate. A tick that fires while the previous iteration is
// still running is skipped and counted, never queued, so a slow iteration can
// not pile up subagents. State is session-scoped: timers live in this process
// and are dropped on shutdown, reload, or a session switch.

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { Text } from "@earendil-works/pi-tui";
import { Type } from "typebox";
import { type CronSpec, nextCronTime, parseCronExpression } from "./lib/cron-expr.ts";
import { availableModels, resolveModel, resolveModelToken } from "./lib/model-choice.ts";
import {
  SUBAGENT_FINISHED_CHANNEL,
  SUBAGENT_SERVICE_CHANNEL,
  type SubagentEndStatus,
  type SubagentFinishedEvent,
  type SubagentService,
  type SubagentServiceReply,
} from "./lib/subagent-bus.ts";

const MAX_JOBS = 16;
const MIN_INTERVAL_MS = 30_000;
/** Recent iterations kept per job; the prompts and reports themselves are not small. */
const RUN_HISTORY_LIMIT = 20;
/** Output carried from an iteration into the next one's task. */
const TASK_CONTEXT_CAP = 2_000;
/** Output carried into the main agent's notification. */
const NOTIFY_OUTPUT_CAP = 2_500;
const UI_REFRESH_MS = 5_000;
/** setTimeout overflows past this (~24.8 days); longer waits are re-armed in hops. */
const MAX_TIMEOUT_MS = 2_147_483_647 - 60_000;

const USAGE = [
  "Usage:",
  "  /cron <schedule> [<model>] <prompt>   start a job",
  "  /cron                                 list jobs",
  "  /cron stop [<id>...]                  stop one job, or all when no id is given",
  "",
  "schedule, either form:",
  "  interval  s/m/h, decimals allowed: 30m, 1h, 0.5h, 1h30m (minimum 30s).",
  "            Counts from now, so the first iteration runs immediately.",
  "  cron      five fields in local time: minute hour day-of-month month day-of-week",
  '            "0 18-23,0-9 * * *"  hourly from 18:00 through 09:59',
  '            "*/15 9-17 * * MON-FRI"  every 15 minutes during office hours',
  "            macros: @hourly @daily @midnight @weekly @monthly @yearly",
  "            Waits for the next match, so a job created outside its window stays quiet.",
  "            A cron expression may be prefixed with cron: to be explicit.",
  'model: full "provider/id" or a bare model id; omit to inherit the session model',
].join("\n");

const UNIT_MS: Record<string, number> = { s: 1000, m: 60_000, h: 3_600_000 };

/** When a job fires: a fixed interval measured between ticks, or wall-clock cron. */
type Schedule =
  | { kind: "interval"; ms: number; text: string }
  | { kind: "cron"; spec: CronSpec; text: string };

/** One dispatch of a job. Only recent runs are kept; `iteration` survives pruning. */
interface CronRun {
  iteration: number;
  subagentId: string;
  /** The prompt, schedule, and model this iteration was dispatched with, frozen for the report. */
  prompt: string;
  scheduleText: string;
  model?: string;
  startedAt: number;
  status: SubagentEndStatus | "running";
  endedAt?: number;
  output?: string;
  error?: string;
}

interface CronJob {
  id: string;
  schedule: Schedule;
  /** Resolved provider/id, or undefined to inherit the dispatching session model. */
  model?: string;
  prompt: string;
  createdAt: number;
  /** Iterations started so far; keeps counting after old runs are pruned. */
  iterations: number;
  /** Recent runs, newest last. */
  runs: CronRun[];
  /** Ticks skipped because the previous iteration was still running. */
  skipped: number;
  nextRunAt: number;
  timer?: ReturnType<typeof setTimeout>;
  /** Set by cron_stop: no further ticks; an in-flight iteration may finish. */
  stopRequested: boolean;
}

interface NewJobSpec {
  schedule: Schedule;
  model?: string;
  prompt: string;
}

/** Parse "30m", "1h", "0.5h" or "1h30m" into milliseconds. Units are case-insensitive. */
function parseInterval(text: string): number | undefined {
  const normalized = text.trim().toLowerCase();
  if (!/^\d+(?:\.\d+)?[smh](?:\d+(?:\.\d+)?[smh])*$/.test(normalized)) return undefined;
  let total = 0;
  for (const [, amount, unit] of normalized.matchAll(/(\d+(?:\.\d+)?)([smh])/g)) {
    total += Number(amount) * UNIT_MS[unit];
  }
  return Number.isFinite(total) ? total : undefined;
}

/** Compact duration: 42s, 12m09s, 1h07m. */
function formatDuration(ms: number): string {
  const totalSeconds = Math.max(0, Math.round(ms / 1000));
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;
  if (hours > 0) return `${hours}h${minutes.toString().padStart(2, "0")}m`;
  if (minutes > 0) return `${minutes}m${seconds.toString().padStart(2, "0")}s`;
  return `${seconds}s`;
}

/** Wall-clock stamp in local time: 2024-05-06 18:00. */
function formatClock(timestamp: number): string {
  const date = new Date(timestamp);
  const pad = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

/**
 * Split off the schedule at the front of `input`, leaving the prompt behind.
 *
 * An interval is a single token; a cron expression is five tokens (or one for a
 * macro). The remaining text keeps its original spacing, so a multi-line prompt
 * survives the command path intact.
 */
function readSchedule(
  input: string,
): { ok: true; schedule: Schedule; rest: string } | { ok: false; error: string } {
  const trimmed = input.trimStart();
  const prefix = /^cron:\s*/i.exec(trimmed);
  const body = prefix ? trimmed.slice(prefix[0].length) : trimmed;
  if (prefix && !body) {
    return { ok: false, error: `The cron: prefix needs an expression after it.\n\n${USAGE}` };
  }
  const first = /^\S*/.exec(body)?.[0] ?? "";
  // A macro such as @daily is one token; a plain expression is five.
  const width = first.startsWith("@") ? 1 : 5;

  const intervalMs = prefix ? undefined : parseInterval(first);
  if (intervalMs !== undefined) {
    if (intervalMs < MIN_INTERVAL_MS) {
      return {
        ok: false,
        error: `Interval ${first} is too short; the minimum is ${MIN_INTERVAL_MS / 1000}s.`,
      };
    }
    return {
      ok: true,
      schedule: { kind: "interval", ms: intervalMs, text: first },
      rest: body.slice(first.length).trimStart(),
    };
  }

  const { head, rest } = takeTokens(body, width);
  const parsed = parseCronExpression(head);
  if (parsed.ok) {
    // A prompt that starts with a valid day-of-week token such that tokens 2..6
    // also parse as a five-field cron expression is likely a seconds-prefixed
    // expression; require an explicit cron: prefix to disambiguate.
    const following = /^\S+/.exec(rest)?.[0];
    if (!prefix && width === 5 && following) {
      const shifted = `${head.split(/\s+/).slice(1).join(" ")} ${following}`;
      if (parseCronExpression(shifted).ok) {
        return { ok: false, error: secondsHint(`${head} ${following}`, head) };
      }
    }
    return { ok: true, schedule: { kind: "cron", spec: parsed.spec, text: head }, rest };
  }
  // The first five fields did not parse, but dropping the first token might:
  // that is a seconds-prefixed expression as well.
  const leading = takeTokens(body, 6).head;
  if (!prefix && width === 5 && parseCronExpression(leading.split(/\s+/).slice(1).join(" ")).ok) {
    return { ok: false, error: secondsHint(leading) };
  }
  const hint = prefix ? "\nIf that was meant as a cron expression: " + parsed.error : "";
  return { ok: false, error: `Unrecognised schedule "${first}".${hint}\n\n${USAGE}` };
}

/** Six cron fields: the extra leading field is read as seconds, which we do not schedule on. */
function secondsHint(expression: string, fiveFieldHead?: string): string {
  const [, ...five] = expression.trim().split(/\s+/);
  const escapeHint = fiveFieldHead
    ? ` If your prompt really starts with that extra word, prefix the expression with cron: ("cron:${fiveFieldHead}").`
    : "";
  return (
    `"${expression}" reads as a six-field expression; seconds are not supported, drop the leading field ("${five.join(" ")}").` +
    escapeHint
  );
}

/** The first `count` whitespace-separated tokens of `text`, plus what follows them. */
function takeTokens(text: string, count: number): { head: string; rest: string } {
  let index = 0;
  for (let taken = 0; taken < count; taken++) {
    while (index < text.length && /\s/.test(text[index])) index++;
    if (index >= text.length) break;
    while (index < text.length && !/\s/.test(text[index])) index++;
  }
  return { head: text.slice(0, index).trim(), rest: text.slice(index).trimStart() };
}

/** A schedule given on its own (tool parameter): an interval or a cron expression. */
function parseScheduleArgument(
  text: string,
): { ok: true; schedule: Schedule } | { ok: false; error: string } {
  const trimmed = text.trim();
  const intervalMs = parseInterval(trimmed);
  if (intervalMs !== undefined) {
    if (intervalMs < MIN_INTERVAL_MS) {
      return {
        ok: false,
        error: `Interval ${trimmed} is too short; the minimum is ${MIN_INTERVAL_MS / 1000}s.`,
      };
    }
    return { ok: true, schedule: { kind: "interval", ms: intervalMs, text: trimmed } };
  }
  const expression = trimmed.replace(/^cron:\s*/i, "");
  const parsed = parseCronExpression(expression);
  if (!parsed.ok) {
    return {
      ok: false,
      error: `${parsed.error}\nEither five cron fields in local time (minute hour day-of-month month day-of-week), or an interval such as "30m".`,
    };
  }
  return { ok: true, schedule: { kind: "cron", spec: parsed.spec, text: expression } };
}

/** "every 30m" / 'cron "0 18-23,0-9 * * *"'. */
function scheduleLabel(schedule: Schedule): string {
  return schedule.kind === "interval" ? `every ${schedule.text}` : `cron "${schedule.text}"`;
}

/** The next fire strictly after `now`, or undefined when the schedule never fires. */
function nextFireAt(schedule: Schedule, now: number): number | undefined {
  if (schedule.kind === "interval") return now + schedule.ms;
  return nextCronTime(schedule.spec, now);
}

/** The upcoming fires, so a caller can see the schedule it actually asked for. */
function previewFires(schedule: Schedule, from: number, count: number): number[] {
  const times: number[] = [];
  let cursor = from;
  for (let index = 0; index < count; index++) {
    const next = nextFireAt(schedule, cursor);
    if (next === undefined) break;
    times.push(next);
    cursor = next;
  }
  return times;
}

function statusIcon(status: CronRun["status"] | undefined): string {
  switch (status) {
    case "running":
      return "⏳";
    case "completed":
      return "✓";
    case "failed":
      return "✗";
    case "aborted":
    case "destroyed":
      return "◼";
    default:
      return "·";
  }
}

/** "anthropic/deepseek-v3" -> "deepseek-v3". */
function shortModel(model: string): string {
  const inner = /^inherit\((.+)\)$/.exec(model)?.[1] ?? model;
  return inner.split("/").pop() ?? inner;
}

function trimText(text: string, max: number): string {
  const trimmed = text.trim();
  if (trimmed.length <= max) return trimmed;
  return `${trimmed.slice(0, max)}\n… (${trimmed.length - max} chars trimmed)`;
}

export default function (pi: ExtensionAPI) {
  const jobs = new Map<string, CronJob>();
  let counter = 0;
  let lastCtx: ExtensionContext | undefined;
  let uiTicker: ReturnType<typeof setInterval> | undefined;
  let shuttingDown = false;

  function activeRun(job: CronJob): CronRun | undefined {
    const last = job.runs[job.runs.length - 1];
    return last?.status === "running" ? last : undefined;
  }

  function lastFinishedRun(job: CronJob): CronRun | undefined {
    for (let i = job.runs.length - 1; i >= 0; i--) {
      if (job.runs[i].status !== "running") return job.runs[i];
    }
    return undefined;
  }

  /** Where the job stands, with an absolute clock for cron schedules. */
  function nextLabel(job: CronJob): string {
    if (job.stopRequested) return "stopping";
    const wait = formatDuration(job.nextRunAt - Date.now());
    return job.schedule.kind === "cron"
      ? `next ${formatClock(job.nextRunAt)} (in ${wait})`
      : `next in ${wait}`;
  }

  function jobLine(job: CronJob): string {
    const run = activeRun(job);
    const last = lastFinishedRun(job);
    const state = run
      ? `running ${run.subagentId} ${formatDuration(Date.now() - run.startedAt)}`
      : nextLabel(job);
    const stats = `${job.iterations} run${job.iterations === 1 ? "" : "s"}${job.skipped ? `, ${job.skipped} skipped` : ""}`;
    const lastNote = last
      ? `${statusIcon(last.status)} ${last.status} #${last.iteration}`
      : run
        ? `#${run.iteration} in flight`
        : "not run yet";
    const preview = job.prompt.replace(/\s+/g, " ").trim();
    const short = preview.length > 48 ? `${preview.slice(0, 48)}…` : preview;
    return `⏱ ${job.id} ${scheduleLabel(job.schedule)} ${shortModel(job.model ?? "inherit")} · ${stats} · ${lastNote} · ${state} · ${short}`;
  }

  function ensureUiTicker(): void {
    if (jobs.size > 0 && uiTicker === undefined) {
      uiTicker = setInterval(refreshUi, UI_REFRESH_MS);
      uiTicker.unref?.();
    } else if (jobs.size === 0 && uiTicker !== undefined) {
      clearInterval(uiTicker);
      uiTicker = undefined;
    }
  }

  function refreshUi(): void {
    ensureUiTicker();
    const ctx = lastCtx;
    if (!ctx?.hasUI) return;
    if (jobs.size === 0) {
      ctx.ui.setWidget("cron", undefined);
      ctx.ui.setStatus("cron", undefined);
      return;
    }
    ctx.ui.setStatus("cron", `⏱ ${jobs.size} cron job${jobs.size > 1 ? "s" : ""} — /cron`);
    ctx.ui.setWidget("cron", [...jobs.values()].map(jobLine));
  }

  /** Ask the subagent extension for its live registry; undefined when it is not loaded. */
  function requestSubagentService(): SubagentService | undefined {
    let service: SubagentService | undefined;
    const reply: SubagentServiceReply = (replied) => {
      service = replied;
    };
    pi.events.emit(SUBAGENT_SERVICE_CHANNEL, reply);
    return service;
  }

  function schedule(job: CronJob, delayMs: number): void {
    if (job.timer) clearTimeout(job.timer);
    const delay = Math.max(0, delayMs);
    job.nextRunAt = Date.now() + delay;
    armTimer(job);
    refreshUi();
  }

  /**
   * Wait out `job.nextRunAt`, in hops when it is further away than a single
   * timeout can express — a yearly cron expression would otherwise wrap around
   * and fire at once.
   */
  function armTimer(job: CronJob): void {
    const remaining = Math.max(0, job.nextRunAt - Date.now());
    job.timer = setTimeout(
      () => {
        job.timer = undefined;
        if (shuttingDown || job.stopRequested) return;
        // Woken a touch early, or a long hop expired: keep waiting.
        if (Date.now() < job.nextRunAt) {
          armTimer(job);
          return;
        }
        tick(job);
      },
      Math.min(remaining, MAX_TIMEOUT_MS),
    );
    job.timer.unref?.();
  }

  /** Book the tick after the current one; the schedule itself decides when that is. */
  function scheduleNext(job: CronJob): void {
    if (shuttingDown || job.stopRequested) return;
    const next = nextFireAt(job.schedule, Date.now());
    if (next === undefined) {
      failJob(job, `${scheduleLabel(job.schedule)} has no upcoming fire time`);
      return;
    }
    schedule(job, next - Date.now());
  }

  /**
   * The task a tick hands to its subagent. Iterations share no context, so the
   * previous report travels with the prompt; without it a fresh subagent can
   * only infer progress from the working tree.
   */
  function buildTask(job: CronJob, iteration: number): string {
    const parts = [
      job.prompt,
      "",
      "---",
      `Scheduled iteration #${iteration} of cron job ${job.id}, on the ${scheduleLabel(job.schedule)} schedule. An orchestrating agent reviews your report once you finish.`,
    ];
    const previous = lastFinishedRun(job);
    if (previous) {
      const report = trimText(previous.output || previous.error || "", TASK_CONTEXT_CAP);
      if (report) {
        parts.push("", `Report from the previous iteration (#${previous.iteration}):`, report);
      }
    }
    return parts.join("\n");
  }

  /** Deliver an iteration's outcome to the orchestrating agent. */
  function notifyMain(job: CronJob, run: CronRun): void {
    const lines = [
      `${statusIcon(run.status)} ${job.id} iteration #${run.iteration} ${run.status} — subagent ${run.subagentId}, ${run.scheduleText}${run.model ? `, ${run.model}` : ""}`,
    ];
    if (run.error) lines.push(`Error: ${run.error.split("\n")[0]}`);
    lines.push("", "Prompt:", run.prompt.trim(), "");
    lines.push("Result:", trimText(run.output ?? "", NOTIFY_OUTPUT_CAP) || "(no output)", "");

    if (job.stopRequested) {
      lines.push("This job was stopped; no further iterations are scheduled.");
    } else {
      const skipped =
        job.skipped > 0 ? ` (${job.skipped} tick(s) skipped while a run was going)` : "";
      lines.push(
        "An iteration just finished. The prompt above is a recurring instruction, not a one-shot goal:",
        `the default is to do nothing and let the loop continue (${nextLabel(job)}${skipped}).`,
        `- Work is definitively complete, or this loop should be replaced → cron_stop("${job.id}").`,
        "- Later iterations need different instructions → cron_update.",
        "- Otherwise → leave it running.",
      );
    }

    pi.sendMessage(
      {
        customType: "cron",
        content: lines.join("\n"),
        display: true,
        details: {
          jobId: job.id,
          iteration: run.iteration,
          subagentId: run.subagentId,
          status: run.status,
          nextRunAt: job.nextRunAt,
        },
      },
      { triggerTurn: true, deliverAs: "followUp" },
    );
  }

  function stopJob(job: CronJob): void {
    job.stopRequested = true;
    if (job.timer) {
      clearTimeout(job.timer);
      job.timer = undefined;
    }
    // An iteration already running keeps running: killing it mid-edit could
    // leave the working tree half-changed. It is removed when that run lands.
    if (!activeRun(job)) jobs.delete(job.id);
    refreshUi();
  }

  /** Stop a job that cannot continue (no subagent extension, spawn failure). */
  function failJob(job: CronJob, reason: string): void {
    stopJob(job);
    if (shuttingDown) return;
    pi.sendMessage(
      {
        customType: "cron",
        content: `✗ ${job.id} stopped: ${reason}`,
        display: true,
        details: { jobId: job.id, error: reason },
      },
      { triggerTurn: true, deliverAs: "followUp" },
    );
  }

  function tick(job: CronJob): void {
    job.timer = undefined;
    if (shuttingDown || job.stopRequested) return;

    // Fixed-rate: book the next tick before running, so a slow iteration only
    // skips intervening ticks instead of shifting the whole schedule.
    scheduleNext(job);
    if (job.stopRequested) return;

    if (activeRun(job)) {
      job.skipped++;
      refreshUi();
      return;
    }
    const ctx = lastCtx;
    if (!ctx) return;

    const service = requestSubagentService();
    if (!service) {
      failJob(job, "the subagent extension is not loaded (subagent.ts)");
      return;
    }

    const iteration = job.iterations + 1;
    const result = service.create([{ task: buildTask(job, iteration), model: job.model }], ctx);
    if (result.created.length === 0) {
      failJob(job, result.failures.join("; ") || "subagent creation failed");
      return;
    }
    const handle = result.created[0];
    job.iterations = iteration;
    job.runs.push({
      iteration,
      subagentId: handle.id,
      prompt: job.prompt,
      scheduleText: scheduleLabel(job.schedule),
      model: job.model,
      startedAt: Date.now(),
      status: "running",
    });
    if (job.runs.length > RUN_HISTORY_LIMIT) job.runs.shift();
    refreshUi();
  }

  function startJob(spec: NewJobSpec, ctx: ExtensionContext): CronJob | string {
    if (jobs.size >= MAX_JOBS) {
      return `Already ${jobs.size} cron jobs; the maximum is ${MAX_JOBS}. Stop one first.`;
    }
    if (nextFireAt(spec.schedule, Date.now()) === undefined) {
      return `${scheduleLabel(spec.schedule)} never fires; check the day-of-month and month fields.`;
    }
    if (!requestSubagentService()) {
      return "the subagent extension is not loaded (subagent.ts)";
    }
    lastCtx = ctx;
    const job: CronJob = {
      id: `cron-${++counter}`,
      schedule: spec.schedule,
      model: spec.model,
      prompt: spec.prompt,
      createdAt: Date.now(),
      iterations: 0,
      runs: [],
      skipped: 0,
      nextRunAt: 0,
      stopRequested: false,
    };
    jobs.set(job.id, job);
    // An interval starts counting from creation and so fires at once; a cron
    // expression is wall-clock and waits for its next match, which keeps a job
    // created outside its window quiet.
    if (job.schedule.kind === "interval") tick(job);
    else scheduleNext(job);
    refreshUi();
    return job;
  }

  function parseStart(
    input: string,
    ctx: ExtensionContext,
  ): { ok: true; spec: NewJobSpec } | { ok: false; error: string } {
    const read = readSchedule(input);
    if (!read.ok) return read;

    // Keep the prompt verbatim after the schedule, minus a leading model token.
    let remainder = read.rest;
    let model: string | undefined;
    const [head = "", ...tail] = remainder.split(/\s+/);
    if (head && tail.length > 0) {
      const resolved = resolveModelToken(availableModels(ctx), head);
      if (resolved) {
        model = resolved;
        remainder = remainder.slice(head.length).trimStart();
      }
    }
    if (!remainder) {
      return { ok: false, error: `A prompt is required.\n\n${USAGE}` };
    }
    return { ok: true, spec: { schedule: read.schedule, model, prompt: remainder } };
  }

  function listText(): string {
    if (jobs.size === 0) return `No cron jobs.\n\n${USAGE}`;
    const lines = [`⏱ ${jobs.size} cron job${jobs.size === 1 ? "" : "s"}`];
    for (const job of jobs.values()) {
      const run = activeRun(job);
      const last = lastFinishedRun(job);
      lines.push(
        "",
        `${job.id} — ${scheduleLabel(job.schedule)}, model ${job.model ?? "inherit"}, ${job.iterations} run(s)${job.skipped ? `, ${job.skipped} skipped` : ""}`,
      );
      lines.push(`  prompt: ${trimText(job.prompt, 200).replace(/\n/g, " ")}`);
      if (run) {
        lines.push(
          `  now: ${statusIcon("running")} ${run.subagentId} ${formatDuration(Date.now() - run.startedAt)} (iteration #${run.iteration})`,
        );
      }
      if (last) {
        const head = (last.output ?? last.error ?? "").split("\n")[0];
        lines.push(
          `  last: ${statusIcon(last.status)} ${last.status} #${last.iteration} — ${head.slice(0, 120)}`,
        );
      }
      lines.push(
        job.stopRequested ? "  state: stopping after the current iteration" : `  ${nextLabel(job)}`,
      );
    }
    return lines.join("\n");
  }

  const unsubscribeFinished = pi.events.on(SUBAGENT_FINISHED_CHANNEL, (data: unknown) => {
    const event = data as SubagentFinishedEvent | undefined;
    if (!event || shuttingDown) return;
    for (const job of jobs.values()) {
      const run = activeRun(job);
      if (!run || run.subagentId !== event.id) continue;
      run.status = event.status;
      run.endedAt = event.finishedAt;
      run.output = event.output;
      run.error = event.error;
      notifyMain(job, run);
      if (job.stopRequested) jobs.delete(job.id);
      refreshUi();
      return;
    }
  });

  pi.on("session_start", async (_event, ctx) => {
    lastCtx = ctx;
    shuttingDown = false;
    refreshUi();
  });

  pi.on("session_shutdown", async () => {
    shuttingDown = true;
    unsubscribeFinished();
    for (const job of jobs.values()) {
      if (job.timer) clearTimeout(job.timer);
      job.timer = undefined;
    }
    jobs.clear();
    refreshUi();
  });

  pi.on("tool_result", (event) => {
    if (!event.toolName.startsWith("cron_")) return;
    return (event.details as { isError?: boolean } | undefined)?.isError
      ? { isError: true }
      : undefined;
  });

  pi.registerCommand("cron", {
    description:
      "Run a prompt through a subagent on a schedule: /cron <interval|cron expression> [<model>] <prompt>",
    handler: async (args, ctx) => {
      lastCtx = ctx;
      const input = args.trim();

      if (!input || input === "list") {
        ctx.ui.notify(listText(), "info");
        return;
      }
      if (input === "help" || input === "-h" || input === "--help") {
        ctx.ui.notify(USAGE, "info");
        return;
      }
      if (/^stop(?:\s|$)/.test(input)) {
        const ids = input.slice("stop".length).trim().split(/\s+/).filter(Boolean);
        const targets = ids.length === 0 ? [...jobs.keys()] : ids;
        if (targets.length === 0) {
          ctx.ui.notify("No cron jobs to stop.", "info");
          return;
        }
        const lines: string[] = [];
        for (const id of targets) {
          const job = jobs.get(id);
          if (!job) {
            lines.push(`✗ ${id} unknown`);
            continue;
          }
          const running = activeRun(job);
          stopJob(job);
          lines.push(
            running ? `◼ ${id} will stop after ${running.subagentId} finishes` : `◼ ${id} stopped`,
          );
        }
        ctx.ui.notify(lines.join("\n"), "info");
        return;
      }

      const parsed = parseStart(input, ctx);
      if (!parsed.ok) {
        ctx.ui.notify(parsed.error, "warning");
        return;
      }
      const job = startJob(parsed.spec, ctx);
      if (typeof job === "string") {
        ctx.ui.notify(job, "warning");
        return;
      }
      const first = job.runs[0];
      if (!jobs.has(job.id)) {
        ctx.ui.notify(`✗ ${job.id} did not start; see the message above.`, "warning");
        return;
      }
      const where = first ? ` → ${first.subagentId}` : ` · ${nextLabel(job)}`;
      ctx.ui.notify(
        `⏱ ${job.id} started: ${scheduleLabel(job.schedule)}${job.model ? `, ${job.model}` : ", inherit model"}${where}`,
        "info",
      );
    },
  });

  function jobDetails(job: CronJob) {
    const last = lastFinishedRun(job);
    return {
      id: job.id,
      schedule: job.schedule.text,
      scheduleKind: job.schedule.kind,
      model: job.model ?? "inherit",
      prompt: job.prompt,
      runs: job.iterations,
      skipped: job.skipped,
      running: activeRun(job)?.subagentId,
      stopping: job.stopRequested,
      lastStatus: last?.status,
      lastOutput: last ? trimText(last.output ?? "", NOTIFY_OUTPUT_CAP) : undefined,
      nextRunAt: job.stopRequested ? undefined : job.nextRunAt,
    };
  }

  pi.registerTool({
    name: "cron_create",
    label: "Cron Create",
    description: [
      "Schedule a recurring prompt. Every fire dispatches a subagent whose report comes back to this conversation.",
      'schedule is either five cron fields read in local time, or an interval such as "30m", "1h30m".',
      'Cron fields are minute hour day-of-month month day-of-week; hours that wrap past midnight are written on both sides, so hourly from 18:00 through 09:59 is "0 18-23,0-9 * * *".',
      'A backwards range such as "0 18-9 * * *" is rejected rather than guessed at; rewrite it as two ranges.',
      "Macros @hourly, @daily, @midnight, @weekly, @monthly, @yearly are accepted.",
      "A cron schedule first fires at its next matching time; an interval fires immediately.",
      "The reply lists the upcoming fire times: read them back to the user so a misread schedule is caught now, not at the first fire.",
    ].join(" "),
    parameters: Type.Object({
      prompt: Type.String({ description: "What each iteration should do" }),
      schedule: Type.String({
        description:
          'Five cron fields ("0 18-23,0-9 * * *"), a macro ("@daily"), or an interval ("30m", "2h")',
      }),
      model: Type.Optional(
        Type.String({
          description:
            'Full "provider/id", a bare model id, or "inherit". Resolved against the catalogue; unknown or ambiguous names are an error.',
        }),
      ),
    }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const schedule = parseScheduleArgument(params.schedule);
      if (!schedule.ok) {
        return {
          content: [{ type: "text", text: schedule.error }],
          details: { isError: true },
        };
      }
      // Refuse a schedule that cannot fire before a job exists for it.
      if (nextFireAt(schedule.schedule, Date.now()) === undefined) {
        return {
          content: [
            {
              type: "text",
              text: `${scheduleLabel(schedule.schedule)} never fires; check the day-of-month and month fields.`,
            },
          ],
          details: { isError: true },
        };
      }
      const prompt = params.prompt.trim();
      if (!prompt) {
        return {
          content: [{ type: "text", text: "The prompt cannot be empty." }],
          details: { isError: true },
        };
      }

      let model: string | undefined;
      if (params.model !== undefined) {
        const query = params.model.trim();
        if (query !== "inherit") {
          const resolved = resolveModel(availableModels(ctx), query);
          if (!resolved.ok) {
            return {
              content: [{ type: "text", text: resolved.error }],
              details: { isError: true },
            };
          }
          model = resolved.model;
        }
      }

      const job = startJob({ schedule: schedule.schedule, model, prompt }, ctx);
      if (typeof job === "string") {
        return {
          content: [{ type: "text", text: job }],
          details: { isError: true },
        };
      }
      if (!jobs.has(job.id)) {
        return {
          content: [{ type: "text", text: `✗ ${job.id} did not start; see the message above.` }],
          details: { isError: true },
        };
      }

      const upcoming = previewFires(job.schedule, Date.now(), 3);
      const lines = [
        `⏱ ${job.id} created: ${scheduleLabel(job.schedule)}, model ${job.model ?? "inherit"}`,
      ];
      if (job.schedule.kind === "interval") {
        lines.push(`  first iteration running now (${job.runs[0]?.subagentId ?? "dispatched"})`);
      }
      if (upcoming.length > 0) {
        lines.push(`  upcoming (local time): ${upcoming.map(formatClock).join(", ")}`);
      }
      lines.push(`  prompt: ${trimText(job.prompt, 200).replace(/\n/g, " ")}`);
      return {
        content: [{ type: "text", text: lines.join("\n") }],
        details: {
          jobId: job.id,
          schedule: job.schedule.text,
          scheduleKind: job.schedule.kind,
          nextFires: upcoming,
          isError: false,
        },
      };
    },

    renderCall(args, theme) {
      return new Text(
        theme.fg("toolTitle", theme.bold("cron_create ")) +
          theme.fg("accent", args.schedule ?? "") +
          theme.fg(
            "muted",
            args.prompt ? ` — ${args.prompt.replace(/\s+/g, " ").slice(0, 60)}` : "",
          ),
        0,
        0,
      );
    },

    renderResult(result, _options, theme) {
      const details = result.details as
        | { jobId?: string; nextFires?: number[]; isError?: boolean }
        | undefined;
      const text = result.content[0];
      if (details?.isError || !details?.jobId) {
        return new Text(theme.fg("error", text?.type === "text" ? text.text : "failed"), 0, 0);
      }
      const fires = (details.nextFires ?? []).map(formatClock).join(", ");
      return new Text(
        `${theme.fg("success", "✓")} ${theme.fg("accent", details.jobId)} ${theme.fg("muted", fires)}`,
        0,
        0,
      );
    },
  });

  pi.registerTool({
    name: "cron_list",
    label: "Cron List",
    description:
      "List scheduled cron jobs: schedule, model, iteration count, last result, and the next fire time.",
    parameters: Type.Object({}),

    async execute(_toolCallId, _params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      return {
        content: [{ type: "text", text: listText() }],
        details: { jobs: [...jobs.values()].map(jobDetails) },
      };
    },

    renderCall(_args, theme) {
      return new Text(theme.fg("toolTitle", theme.bold("cron_list ")), 0, 0);
    },

    renderResult(result, _options, theme) {
      const details = result.details as { jobs: { id: string; runs: number }[] } | undefined;
      if (!details?.jobs.length) return new Text(theme.fg("muted", "(no cron jobs)"), 0, 0);
      const lines = details.jobs.map(
        (j) => `${theme.fg("accent", j.id)} ${theme.fg("muted", `${j.runs} run(s)`)}`,
      );
      return new Text(lines.join("\n"), 0, 0);
    },
  });

  const JobIdsParam = Type.Array(Type.String({ description: 'Cron job id, e.g. "cron-1"' }), {
    minItems: 1,
  });

  pi.registerTool({
    name: "cron_stop",
    label: "Cron Stop",
    description:
      "Stop cron jobs. An iteration already running is allowed to finish; its report still arrives.",
    parameters: Type.Object({ ids: JobIdsParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const stopped: string[] = [];
      const stopping: string[] = [];
      const unknown: string[] = [];
      for (const id of params.ids) {
        const job = jobs.get(id);
        if (!job) {
          unknown.push(id);
          continue;
        }
        const running = activeRun(job);
        stopJob(job);
        if (running) stopping.push(`${id} stops after ${running.subagentId} finishes`);
        else stopped.push(id);
      }
      const lines = [
        ...stopped.map((id) => `◼ ${id} stopped`),
        ...stopping.map((s) => `◼ ${s}`),
        ...unknown.map((id) => `✗ ${id} unknown (live: ${[...jobs.keys()].join(", ") || "none"})`),
      ];
      return {
        content: [{ type: "text", text: lines.join("\n") }],
        details: { stopped, stopping, unknown, isError: stopped.length + stopping.length === 0 },
      };
    },

    renderCall(args, theme) {
      return new Text(
        theme.fg("toolTitle", theme.bold("cron_stop ")) +
          theme.fg("warning", (args.ids ?? []).join(", ")),
        0,
        0,
      );
    },

    renderResult(result, _options, theme) {
      const details = result.details as
        | { stopped: string[]; stopping: string[]; unknown: string[] }
        | undefined;
      if (!details) {
        const text = result.content[0];
        return new Text(text?.type === "text" ? text.text : "(no output)", 0, 0);
      }
      const lines = [
        ...details.stopped.map(
          (id) =>
            `${theme.fg("muted", "◼")} ${theme.fg("accent", id)} ${theme.fg("muted", "stopped")}`,
        ),
        ...details.stopping.map((s) => `${theme.fg("muted", "◼")} ${theme.fg("warning", s)}`),
        ...details.unknown.map((id) => theme.fg("error", `✗ ${id} unknown`)),
      ];
      return new Text(lines.join("\n") || theme.fg("muted", "(nothing stopped)"), 0, 0);
    },
  });

  pi.registerTool({
    name: "cron_update",
    label: "Cron Update",
    description:
      'Change a cron job: its prompt, its schedule (an interval like "30m" or five cron fields like "0 18-23,0-9 * * *"), or its model ("inherit" to stop pinning one).',
    parameters: Type.Object({
      id: Type.String({ description: 'Cron job id, e.g. "cron-1"' }),
      prompt: Type.Optional(
        Type.String({ description: "Replacement instructions for later iterations" }),
      ),
      schedule: Type.Optional(
        Type.String({
          description:
            'Replacement schedule: an interval ("30m", "2h") or five cron fields in local time ("0 18-23,0-9 * * *")',
        }),
      ),
      model: Type.Optional(
        Type.String({
          description:
            'Full "provider/id", a bare model id, or "inherit". Resolved against the catalogue; unknown or ambiguous names are an error.',
        }),
      ),
    }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      const job = jobs.get(params.id);
      if (!job) {
        const live = [...jobs.keys()].join(", ") || "none";
        return {
          content: [{ type: "text", text: `Unknown cron job ${params.id}. Live ids: ${live}.` }],
          details: { jobId: params.id, isError: true },
        };
      }

      if (job.stopRequested) {
        return {
          content: [
            { type: "text", text: `Cron job ${job.id} is stopping and cannot be updated.` },
          ],
          details: { jobId: job.id, isError: true },
        };
      }

      // Validate all fields before mutating the job so a partial error leaves it intact.
      const changed: string[] = [];
      let nextPrompt: string | undefined;
      if (params.prompt !== undefined) {
        const prompt = params.prompt.trim();
        if (!prompt) {
          return {
            content: [{ type: "text", text: "The prompt cannot be empty." }],
            details: { jobId: job.id, isError: true },
          };
        }
        nextPrompt = prompt;
        changed.push("prompt");
      }

      let nextSchedule: Schedule | undefined;
      if (params.schedule !== undefined) {
        const schedule = parseScheduleArgument(params.schedule);
        if (!schedule.ok) {
          return {
            content: [{ type: "text", text: schedule.error }],
            details: { jobId: job.id, isError: true },
          };
        }
        if (nextFireAt(schedule.schedule, Date.now()) === undefined) {
          return {
            content: [
              {
                type: "text",
                text: `${scheduleLabel(schedule.schedule)} never fires; check the day-of-month and month fields.`,
              },
            ],
            details: { jobId: job.id, isError: true },
          };
        }
        nextSchedule = schedule.schedule;
        changed.push("schedule");
      }

      let modelChanged = false;
      let nextModel: string | undefined;
      if (params.model !== undefined) {
        const query = params.model.trim();
        if (query === "inherit") {
          nextModel = undefined;
        } else {
          const resolved = resolveModel(availableModels(ctx), query);
          if (!resolved.ok) {
            return {
              content: [{ type: "text", text: resolved.error }],
              details: { jobId: job.id, isError: true },
            };
          }
          nextModel = resolved.model;
        }
        modelChanged = true;
        changed.push("model");
      }

      if (nextPrompt !== undefined) job.prompt = nextPrompt;
      if (nextSchedule !== undefined) {
        job.schedule = nextSchedule;
        scheduleNext(job);
      }
      if (modelChanged) job.model = nextModel;

      refreshUi();
      const upcoming = previewFires(job.schedule, Date.now(), 3);
      const summary = [
        `⏱ ${job.id} updated: ${changed.length > 0 ? changed.join(", ") : "nothing changed"}`,
        `  ${scheduleLabel(job.schedule)}, model ${job.model ?? "inherit"}`,
      ];
      if (upcoming.length > 0) {
        summary.push(`  upcoming (local time): ${upcoming.map(formatClock).join(", ")}`);
      }
      summary.push(`  prompt: ${trimText(job.prompt, 200).replace(/\n/g, " ")}`);
      return {
        content: [{ type: "text", text: summary.join("\n") }],
        details: { jobId: job.id, changed, nextFires: upcoming, isError: false },
      };
    },

    renderCall(args, theme) {
      const changed = [args.prompt && "prompt", args.schedule && "schedule", args.model && "model"]
        .filter(Boolean)
        .join(", ");
      return new Text(
        theme.fg("toolTitle", theme.bold("cron_update ")) +
          theme.fg("accent", args.id ?? "") +
          theme.fg("muted", changed ? ` (${changed})` : ""),
        0,
        0,
      );
    },

    renderResult(result, _options, theme) {
      const details = result.details as
        | { jobId: string; changed?: string[]; isError?: boolean }
        | undefined;
      if (!details) {
        const text = result.content[0];
        return new Text(text?.type === "text" ? text.text : "(no output)", 0, 0);
      }
      if (details.isError) {
        const text = result.content[0];
        return new Text(theme.fg("error", text?.type === "text" ? text.text : "failed"), 0, 0);
      }
      return new Text(
        `${theme.fg("success", "✓")} ${theme.fg("accent", details.jobId)} ${theme.fg("muted", (details.changed ?? []).join(", "))}`,
        0,
        0,
      );
    },
  });
}
