import type { Message } from "@earendil-works/pi-ai";

export type ToolActivity = {
  tool: string;
  target?: string;
  at: number;
  state: "started" | "ok" | "error";
  exitCode?: number;
  summary?: string;
};

export type AttemptActivity = {
  latest: ToolActivity;
  writes: ToolActivity[];
  commands: ToolActivity[];
};

function compact(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const line = value.trim().replace(/\s+/g, " ");
  return line.length > 180 ? `${line.slice(0, 179)}…` : line || undefined;
}

// Only retain the command or path. In particular, edits and writes carry file contents.
export function toolTarget(tool: string, args?: Record<string, unknown>): string | undefined {
  return compact(tool === "bash" ? args?.command : args?.path);
}

export function addActivity(
  previous: AttemptActivity | undefined,
  entry: ToolActivity,
): AttemptActivity {
  const activity = previous ?? { latest: entry, writes: [], commands: [] };
  activity.latest = entry;
  if (entry.state !== "started") {
    const recent =
      entry.tool === "bash"
        ? activity.commands
        : ["write", "edit"].includes(entry.tool)
          ? activity.writes
          : undefined;
    if (recent) {
      recent.push(entry);
      if (recent.length > 4) recent.shift();
    }
  }
  return activity;
}

export function toolOutcome(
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

// Older sidecars have message records but no tool-execution snapshots. A tool
// result proves execution; an assistant's proposed call alone does not.
export function activityFromMessages(messages: Message[]): AttemptActivity | undefined {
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

export function describeActivity(entry: ToolActivity): string {
  const code = entry.exitCode === undefined ? "" : `, exit ${entry.exitCode}`;
  const ago = Math.max(0, Math.floor((Date.now() - entry.at) / 1000));
  return `${entry.tool}${entry.target ? ` ${entry.target}` : ""} (${entry.state}${code}, ${ago}s ago)${entry.summary ? ` — ${entry.summary}` : ""}`;
}
