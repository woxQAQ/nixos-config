import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import type { Message } from "@earendil-works/pi-ai";
import type { ExtensionContext } from "@earendil-works/pi-coding-agent";
import type { SubagentEndStatus, SubagentUsage } from "./subagent-bus.ts";

const SUBAGENT_ID = /^sa-[0-9a-f]{12}$/;

export type ThinkingLevel = ExtensionContext["thinkingLevel"];

export interface ToolActivity {
  tool: string;
  target?: string;
  at: number;
  state: "started" | "ok" | "error";
  exitCode?: number;
  summary?: string;
}

export interface AttemptActivity {
  latest: ToolActivity;
  writes: ToolActivity[];
  commands: ToolActivity[];
}

export interface SubagentAttempt {
  id: string;
  attempt: number;
  task: string;
  /** Display label and the exact model argument chosen at dispatch. */
  model: string;
  modelArg?: string;
  thinking?: ThinkingLevel;
  cwd: string;
  status: "running" | SubagentEndStatus;
  ownerPid?: number;
  startedAt: number;
  finishedAt?: number;
  error?: string;
  usage: SubagentUsage;
  activity?: AttemptActivity;
}

export type AttemptRef = Pick<SubagentAttempt, "id" | "attempt">;

/**
 * Persistence seam for subagent attempts and transcripts.
 *
 * Two production adapters satisfy this interface:
 * - `FileSubagentStore`: durable sidecar under `<sessionFile>.subagents/` with
 *   cross-runtime atomic reservation.
 * - `MemorySubagentStore`: ephemeral in-memory store for sessions without a
 *   session file, and for fast deterministic behavioral tests.
 */
export interface SubagentStore {
  ids(): string[];
  /** Atomically claim a fresh subagent id; returns false if already taken. */
  reserveId(id: string): boolean;
  /** Return the highest-attempt record for `id`, or undefined when absent. */
  latest(id: string): SubagentAttempt | undefined;
  /**
   * Persist an attempt record atomically.
   * - `"reserve"`: exclusive create; throws when `(id, attempt)` already exists.
   * - `"replace"`: overwrite the current runtime's owned record.
   */
  save(record: SubagentAttempt, mode?: "replace" | "reserve"): void;
  appendMessage(record: AttemptRef, message: Message): void;
  messages(record: AttemptRef): Message[];
}

function isMissing(error: unknown): boolean {
  return (error as NodeJS.ErrnoException).code === "ENOENT";
}

function reserveConflictError(id: string): Error {
  return new Error(`${id} changed in another Pi runtime. Refresh and try again.`);
}

/**
 * Normalize a parsed sidecar record while tolerating legacy disk fields
 * (`childPid`, `stderr`) from older versions and stripping them on read.
 */
function normalizeAttempt(
  raw: unknown,
  expectedId: string,
  expectedAttempt: number,
): SubagentAttempt {
  if (typeof raw !== "object" || raw === null) {
    throw new Error(`Invalid subagent record for ${expectedId} attempt ${expectedAttempt}`);
  }
  const candidate = raw as Record<string, unknown>;
  if (
    candidate.id !== expectedId ||
    candidate.attempt !== expectedAttempt ||
    typeof candidate.task !== "string"
  ) {
    throw new Error(`Invalid subagent record for ${expectedId} attempt ${expectedAttempt}`);
  }
  const record: SubagentAttempt = {
    id: candidate.id as string,
    attempt: candidate.attempt as number,
    task: candidate.task as string,
    model: candidate.model as string,
    cwd: candidate.cwd as string,
    status: candidate.status as SubagentAttempt["status"],
    startedAt: candidate.startedAt as number,
    usage: candidate.usage as SubagentUsage,
  };
  if (candidate.modelArg !== undefined) record.modelArg = candidate.modelArg as string;
  if (candidate.thinking !== undefined) record.thinking = candidate.thinking as ThinkingLevel;
  if (candidate.ownerPid !== undefined) record.ownerPid = candidate.ownerPid as number;
  if (candidate.finishedAt !== undefined) record.finishedAt = candidate.finishedAt as number;
  if (candidate.error !== undefined) record.error = candidate.error as string;
  if (candidate.activity !== undefined) record.activity = candidate.activity as AttemptActivity;
  return record;
}

/** Durable sidecar keeping transcripts out of the main conversation and its forks. */
export class FileSubagentStore implements SubagentStore {
  private directory: string;

  constructor(sessionFile: string) {
    this.directory = `${path.resolve(sessionFile)}.subagents`;
  }

  private list(directory: string): string[] {
    try {
      return fs.readdirSync(directory);
    } catch (error) {
      if (isMissing(error)) return [];
      throw error;
    }
  }

  ids(): string[] {
    return this.list(this.directory).filter((name) => SUBAGENT_ID.test(name));
  }

  reserveId(id: string): boolean {
    fs.mkdirSync(this.directory, { recursive: true, mode: 0o700 });
    try {
      fs.mkdirSync(path.join(this.directory, id), { mode: 0o700 });
      return true;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "EEXIST") return false;
      throw error;
    }
  }

  latest(id: string): SubagentAttempt | undefined {
    if (!SUBAGENT_ID.test(id)) return undefined;
    const directory = path.join(this.directory, id);
    let latest = 0;
    for (const file of this.list(directory)) {
      const match = /^([1-9]\d*)\.json$/.exec(file);
      if (match) latest = Math.max(latest, Number(match[1]));
    }
    if (latest === 0) return undefined;
    const parsed = JSON.parse(fs.readFileSync(path.join(directory, `${latest}.json`), "utf8"));
    return normalizeAttempt(parsed, id, latest);
  }

  save(record: SubagentAttempt, mode: "replace" | "reserve" = "replace"): void {
    const file = this.file(record, "json");
    const temp = `${file}.${randomUUID()}.tmp`;
    try {
      fs.writeFileSync(temp, JSON.stringify(record), { flag: "wx", mode: 0o600 });
      if (mode === "reserve") {
        // Publish the complete record exclusively. Two runtimes racing from the
        // same attempt can reserve the next attempt (or destroy it) only once.
        try {
          fs.linkSync(temp, file);
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
          throw reserveConflictError(record.id);
        }
      } else {
        fs.renameSync(temp, file);
      }
    } finally {
      fs.rmSync(temp, { force: true });
    }
  }

  appendMessage(record: AttemptRef, message: Message): void {
    fs.appendFileSync(this.file(record, "jsonl"), `${JSON.stringify(message)}\n`, { mode: 0o600 });
  }

  messages(record: AttemptRef): Message[] {
    try {
      const text = fs.readFileSync(this.file(record, "jsonl"), "utf8");
      // A crash can tear the last append. Only newline-terminated messages are complete.
      const end = text.lastIndexOf("\n");
      if (end === -1) return [];
      return text
        .slice(0, end)
        .split("\n")
        .filter((line) => line.length > 0)
        .map((line) => JSON.parse(line) as Message);
    } catch (error) {
      if (isMissing(error)) return [];
      throw error;
    }
  }

  private file(record: AttemptRef, extension: "json" | "jsonl"): string {
    return path.join(this.directory, record.id, `${record.attempt}.${extension}`);
  }
}

/** Ephemeral in-memory store with the same reservation and cloning semantics as `FileSubagentStore`. */
export class MemorySubagentStore implements SubagentStore {
  private attempts = new Map<string, Map<number, SubagentAttempt>>();
  private transcripts = new Map<string, Message[]>();

  ids(): string[] {
    return [...this.attempts.keys()].filter((name) => SUBAGENT_ID.test(name));
  }

  reserveId(id: string): boolean {
    if (this.attempts.has(id)) return false;
    this.attempts.set(id, new Map());
    return true;
  }

  latest(id: string): SubagentAttempt | undefined {
    if (!SUBAGENT_ID.test(id)) return undefined;
    const byAttempt = this.attempts.get(id);
    if (!byAttempt || byAttempt.size === 0) return undefined;
    let latestAttempt = 0;
    for (const attempt of byAttempt.keys()) {
      if (attempt > latestAttempt) latestAttempt = attempt;
    }
    const record = byAttempt.get(latestAttempt);
    return record ? structuredClone(record) : undefined;
  }

  save(record: SubagentAttempt, mode: "replace" | "reserve" = "replace"): void {
    let byAttempt = this.attempts.get(record.id);
    if (!byAttempt) {
      byAttempt = new Map();
      this.attempts.set(record.id, byAttempt);
    }
    if (mode === "reserve" && byAttempt.has(record.attempt)) {
      throw reserveConflictError(record.id);
    }
    byAttempt.set(record.attempt, structuredClone(record));
  }

  appendMessage(record: AttemptRef, message: Message): void {
    const key = `${record.id}:${record.attempt}`;
    let list = this.transcripts.get(key);
    if (!list) {
      list = [];
      this.transcripts.set(key, list);
    }
    list.push(structuredClone(message));
  }

  messages(record: AttemptRef): Message[] {
    const list = this.transcripts.get(`${record.id}:${record.attempt}`);
    return list ? structuredClone(list) : [];
  }
}
