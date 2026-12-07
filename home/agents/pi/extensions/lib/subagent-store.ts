import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import type { ExtensionContext } from "@earendil-works/pi-coding-agent";
import type { Message } from "@earendil-works/pi-ai";
import type { AttemptActivity } from "./subagent-activity.ts";
import type { SubagentEndStatus, SubagentUsage } from "./subagent-bus.ts";

const SUBAGENT_ID = /^sa-[0-9a-f]{12}$/;

export interface SubagentAttempt {
  id: string;
  attempt: number;
  task: string;
  /** Display label and the exact CLI arguments chosen at dispatch. */
  model: string;
  modelArg?: string;
  thinking?: ExtensionContext["thinkingLevel"];
  cwd: string;
  status: "running" | SubagentEndStatus;
  ownerPid?: number;
  childPid?: number;
  startedAt: number;
  finishedAt?: number;
  error?: string;
  stderr: string;
  usage: SubagentUsage;
  activity?: AttemptActivity;
}

function isMissing(error: unknown): boolean {
  return (error as NodeJS.ErrnoException).code === "ENOENT";
}

/** A session's sidecar keeps transcripts out of the main conversation and its forks. */
export class SubagentStore {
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
    const record = JSON.parse(fs.readFileSync(path.join(directory, `${latest}.json`), "utf8"));
    if (record.id !== id || record.attempt !== latest || typeof record.task !== "string") {
      throw new Error(`Invalid subagent record for ${id} attempt ${latest}`);
    }
    return record as SubagentAttempt;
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
          throw new Error(`${record.id} changed in another Pi runtime. Refresh and try again.`);
        }
      } else {
        fs.renameSync(temp, file);
      }
    } finally {
      fs.rmSync(temp, { force: true });
    }
  }

  appendMessage(record: SubagentAttempt, message: Message): void {
    fs.appendFileSync(this.file(record, "jsonl"), `${JSON.stringify(message)}\n`, { mode: 0o600 });
  }

  messages(record: SubagentAttempt): Message[] {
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

  private file(record: SubagentAttempt, extension: "json" | "jsonl"): string {
    return path.join(this.directory, record.id, `${record.attempt}.${extension}`);
  }
}
