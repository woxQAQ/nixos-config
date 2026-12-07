import type {
  AgentToolResult,
  ExtensionAPI,
  ExtensionContext,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

import { spawnSync } from "node:child_process";
import { closeSync, existsSync, mkdtempSync, openSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

interface TuicrOptions {
  directory?: string;
  revisions?: string;
}

// Strip terminal escape sequences (CSI, OSC, and ESC+char) from captured output.
const ANSI_REGEX =
  /(?:\x1b\].*?(?:\x1b\\|\x07)|\x1b[\[()#;?]*[0-9;]*[A-Za-z@`\^\[\]{}|~=><]|\x9b[0-9;]*[A-Za-z@`\^\[\]{}|~=><])/g;

function textResult(text: string): AgentToolResult<undefined> {
  return { content: [{ type: "text", text }], details: undefined };
}

/** Run the tuicr TUI and return exported review instructions ("" when none exported). */
async function runTuicr(ctx: ExtensionContext, opts: TuicrOptions): Promise<string> {
  if (ctx.mode !== "tui") {
    throw new Error("tuicr requires interactive TUI mode");
  }

  const targetDir = resolve(ctx.cwd, opts.directory || ".");
  if (!existsSync(targetDir)) {
    throw new Error(`Directory does not exist: ${targetDir}`);
  }
  const git = spawnSync("git", ["rev-parse", "--git-dir"], {
    cwd: targetDir,
    stdio: "ignore",
  });
  if (git.error) {
    throw git.error;
  }
  if (git.status !== 0) {
    throw new Error(`Not a git repository: ${targetDir}`);
  }

  const tuicrArgs: string[] = ["--stdout"];
  if (opts.revisions) {
    tuicrArgs.push("-r", opts.revisions);
  }

  // --stdout writes export to stdout; redirect to a private file so TUI uses stderr.
  const tempDir = mkdtempSync(join(tmpdir(), "tuicr-"));
  const outputFile = join(tempDir, "output.md");
  try {
    await ctx.ui.custom<void>((tui, _theme, _kb, done) => {
      tui.stop();
      let fd: number | undefined;
      try {
        process.stdout.write("\x1b[2J\x1b[H");
        fd = openSync(outputFile, "wx", 0o600);
        const result = spawnSync("tuicr", tuicrArgs, {
          stdio: ["inherit", fd, "inherit"],
          env: process.env,
          cwd: targetDir,
        });
        if (result.error) {
          if ((result.error as NodeJS.ErrnoException).code === "ENOENT") {
            throw new Error("tuicr is not installed. Install via: nix run github:agavra/tuicr");
          }
          throw result.error;
        }
        if (result.signal) {
          throw new Error(`tuicr terminated by ${result.signal}`);
        }
        if (result.status !== 0) {
          throw new Error(`tuicr exited with code ${result.status}`);
        }
      } finally {
        if (fd !== undefined) closeSync(fd);
        tui.start();
        tui.requestRender(true);
      }
      done();
      return { render: () => [], invalidate: () => {} };
    });

    return readFileSync(outputFile, "utf-8").replace(ANSI_REGEX, "").trim();
  } finally {
    rmSync(tempDir, { recursive: true, force: true });
  }
}

export default function (pi: ExtensionAPI) {
  pi.registerTool({
    name: "tuicr",
    label: "tuicr",
    description: "Launch code review. Get feedback from the User.",
    executionMode: "sequential",
    parameters: Type.Object({
      directory: Type.Optional(Type.String({ description: "Git repo path (default: cwd)" })),
      revisions: Type.Optional(Type.String({ description: "Commit range (e.g. HEAD~3..HEAD)" })),
    }),
    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      const result = await runTuicr(ctx, params);
      if (result) {
        return textResult(`Review completed:\n${result}`);
      }
      return textResult(
        "Review completed. No instructions were exported. The user may paste instructions.",
      );
    },
  });

  // Proactive entry: /review [revisions] [directory]
  // Exported instructions are sent to the agent as a user message so it can
  // act on the feedback right away.
  pi.registerCommand("review", {
    description: "Launch tuicr code review (usage: /review [revisions] [directory])",
    handler: async (args, ctx) => {
      const [revisions, directory] = args.trim().split(/\s+/).filter(Boolean);
      try {
        const result = await runTuicr(ctx, { directory, revisions });
        if (result) {
          pi.sendUserMessage(`Review completed:\n${result}`, { deliverAs: "followUp" });
        } else {
          ctx.ui.notify("Review completed. No instructions were exported.", "info");
        }
      } catch (error) {
        ctx.ui.notify(error instanceof Error ? error.message : String(error), "error");
      }
    },
  });
}
