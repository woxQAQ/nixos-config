// Pure presentation and Pi tool-protocol formatting shared by `subagent.ts`
// and `lib/subagent-ui.ts`. Holds no state and imports no TUI primitives.

import type { SubagentCreateResult, SubagentFinishedEvent, SubagentUsage } from "./subagent-bus.ts";
import type {
  SubagentDestroyResult,
  SubagentReport,
  SubagentReportBatch,
  SubagentRetryResult,
  SubagentSnapshot,
  SubagentStatus,
  ToolActivity,
} from "./subagent-core.ts";

export const OUTPUT_CAP_BYTES = 40 * 1024;

export function statusIcon(status: SubagentStatus): string {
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

export function formatTokens(count: number): string {
  if (count < 1000) return count.toString();
  if (count < 10000) return `${(count / 1000).toFixed(1)}k`;
  if (count < 1000000) return `${Math.round(count / 1000)}k`;
  return `${(count / 1000000).toFixed(1)}M`;
}

export function formatUsage(usage: Readonly<SubagentUsage>): string {
  const parts: string[] = [];
  if (usage.turns) parts.push(`${usage.turns} turns`);
  if (usage.input) parts.push(`↑${formatTokens(usage.input)}`);
  if (usage.output) parts.push(`↓${formatTokens(usage.output)}`);
  if (usage.cost) parts.push(`$${usage.cost.toFixed(4)}`);
  return parts.join(" ");
}

/** Compact duration: 42s, 12m09s, 1h07m. */
export function formatElapsed(totalSeconds: number): string {
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  if (minutes >= 60) {
    return `${Math.floor(minutes / 60)}h${(minutes % 60).toString().padStart(2, "0")}m`;
  }
  if (minutes > 0) return `${minutes}m${seconds.toString().padStart(2, "0")}s`;
  return `${seconds}s`;
}

/** "inherit(magpie/remote/codex/gpt-6.2-sol)" -> "gpt-6.2-sol". */
export function shortModelLabel(model: string): string {
  const inner = /^inherit\((.+)\)$/.exec(model)?.[1] ?? model;
  return inner.split("/").pop() ?? inner;
}

export function describeActivity(entry: Readonly<ToolActivity>): string {
  const code = entry.exitCode === undefined ? "" : `, exit ${entry.exitCode}`;
  const ago = Math.max(0, Math.floor((Date.now() - entry.at) / 1000));
  return `${entry.tool}${entry.target ? ` ${entry.target}` : ""} (${entry.state}${code}, ${ago}s ago)${entry.summary ? ` — ${entry.summary}` : ""}`;
}

export function truncateOutput(text: string): string {
  if (Buffer.byteLength(text, "utf8") <= OUTPUT_CAP_BYTES) return text;
  let low = 0;
  let high = Math.min(text.length, OUTPUT_CAP_BYTES);
  while (low < high) {
    const mid = (low + high + 1) >> 1;
    if (Buffer.byteLength(text.slice(0, mid), "utf8") <= OUTPUT_CAP_BYTES) low = mid;
    else high = mid - 1;
  }
  // Avoid splitting a UTF-16 surrogate pair at the truncation boundary.
  if (low > 0) {
    const code = text.charCodeAt(low - 1);
    if (code >= 0xd800 && code <= 0xdbff) low--;
  }
  return `${text.slice(0, low)}\n\n[truncated; full output lives in tool details]`;
}

/** One line per task in the interactive TUI browser. */
export function formatBrowserLine(snapshot: SubagentSnapshot): string {
  const time =
    snapshot.status === "interrupted" ? "" : ` · ${formatElapsed(snapshot.elapsedSeconds)}`;
  const stats = formatUsage(snapshot.usage);
  const activity = snapshot.activeTool ? ` ↪ ${snapshot.activeTool}` : "";
  const task = snapshot.task.replace(/\s+/g, " ").trim();
  const preview = task.length > 48 ? `${task.slice(0, 48)}…` : task;
  const attempt = snapshot.attempt > 1 ? ` #${snapshot.attempt}` : "";
  return `${statusIcon(snapshot.status)} ${snapshot.id}${attempt} ${snapshot.status} · ${shortModelLabel(snapshot.model)}${time}${stats ? ` · ${stats}` : ""}${activity} · ${preview}`;
}

export function formatReport(report: SubagentReport): string {
  const { id, attempt, model, status, canRetry, elapsedSeconds, error, output, usage, activity } =
    report;
  const elapsed = status === "interrupted" ? "" : ` ${elapsedSeconds}s`;
  const stats = formatUsage(usage);
  let text = `${statusIcon(status)} ${id} attempt #${attempt} [${model}] ${status}${elapsed}${stats ? ` · ${stats}` : ""}`;
  if (error) text += `\nError: ${error}`;
  if (activity && (status === "running" || canRetry)) {
    text += `\nLatest tool activity: ${describeActivity(activity.latest)}`;
    if (canRetry) {
      for (const [label, recent] of [
        ["Recent writes/edits", activity.writes],
        ["Recent commands", activity.commands],
      ] as const) {
        if (recent.length) {
          text += `\n${label}:\n${recent.map((entry) => `- ${describeActivity(entry)}`).join("\n")}`;
        }
      }
    }
  }
  if (canRetry) text += "\nUse subagent_retry to start a new attempt.";
  if (status !== "running") {
    const label = status === "completed" ? "" : "Partial output:\n";
    text += `\n\n${label}${truncateOutput(output || "(no output)")}`;
  }
  return text;
}

export function formatReportBatchToolResult(batch: SubagentReportBatch, until?: "all" | "any") {
  const lines: string[] = [];
  if (batch.unknown.length) lines.push(`Unknown subagent id(s): ${batch.unknown.join(", ")}.`);

  const reports: { id: string; attempt: number; status: SubagentStatus; report: string }[] = [];
  const results = batch.results.map((item) => {
    const reportText = formatReport(item);
    lines.push(reportText);
    if (until === "any") {
      reports.push({ id: item.id, attempt: item.attempt, status: item.status, report: reportText });
    }
    return {
      id: item.id,
      attempt: item.attempt,
      status: item.status,
      output: item.output,
      error: item.error,
      usage: item.usage,
      activity: item.activity,
    };
  });

  if (until === "any") lines.push(`pendingIds: ${JSON.stringify(batch.pendingIds)}`);
  const text = lines.join("\n\n") || "(nothing to report)";

  return {
    content: [{ type: "text" as const, text }],
    structuredContent:
      !until || batch.isError
        ? undefined
        : until === "any"
          ? { results: reports, pendingIds: [...batch.pendingIds], unknown: [...batch.unknown] }
          : text,
    details: {
      results,
      pendingIds: [...batch.pendingIds],
      unknown: [...batch.unknown],
      isError: batch.isError,
    },
  };
}

export function formatCreateToolResult(
  result: SubagentCreateResult,
  options: { readonly notify?: boolean; readonly availableModels?: readonly string[] },
) {
  const lines: string[] = [];
  if (result.created.length > 0) {
    lines.push(`Created ${result.created.length} subagent(s), running in background:`);
    for (const h of result.created) {
      lines.push(`- ${h.id} [${h.model}] ${h.task.split("\n")[0].slice(0, 80)}`);
    }
    if (options.notify) {
      lines.push("You will receive a follow-up for each finished attempt.");
    } else {
      lines.push("Use subagent_wait or subagent_result with these ids.");
    }
  }
  if (result.failures.length > 0) {
    lines.push("", "Failed to create:", ...result.failures.map((f) => `- ${f}`));
  }
  if (options.availableModels) {
    lines.push(
      "",
      "Available models (resolve user-mentioned names against this list and pass the full provider/id):",
      ...options.availableModels,
    );
  }
  return {
    content: [{ type: "text" as const, text: lines.join("\n") }],
    details: {
      created: result.created.map((h) => ({ id: h.id, model: h.model, task: h.task })),
      failures: result.failures,
      isError: result.created.length === 0 && result.failures.length > 0,
    },
  };
}

export function formatRetryToolResult(result: SubagentRetryResult) {
  const lines = result.retried.map(({ id, attempt }) => `${id} started attempt #${attempt}`);
  lines.push(...result.failures);
  return {
    content: [{ type: "text" as const, text: lines.join("\n") }],
    details: {
      retried: [...result.retried],
      failures: [...result.failures],
      isError: result.retried.length === 0,
    },
  };
}

export function formatDestroyToolResult(result: SubagentDestroyResult) {
  const lines = result.destroyed.map((id) => `◼ ${id} destroyed`);
  lines.push(...result.failures);
  return {
    content: [{ type: "text" as const, text: lines.join("\n") }],
    details: {
      destroyed: [...result.destroyed],
      failures: [...result.failures],
      isError: result.destroyed.length === 0,
    },
  };
}

export function formatFinishedNotification(event: SubagentFinishedEvent, attempt: number): string {
  const report = [event.error, event.output].filter(Boolean).join("\n\n");
  return `${event.id} attempt #${attempt} ${event.status}${report ? `\n\n${truncateOutput(report)}` : ""}`;
}
