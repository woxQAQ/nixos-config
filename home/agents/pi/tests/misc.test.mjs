import { test } from "bun:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import codemodePretty from "../extensions/codemode-pretty.ts";
import lazygit from "../extensions/lazygit.ts";
import retry from "../extensions/retry.ts";
import tuicr from "../extensions/tuicr.ts";

test("retry navigates to the user message entry id and restores editor text", async () => {
  const commands = new Map();
  const sent = [];
  retry({
    registerCommand: (name, def) => commands.set(name, def),
    sendUserMessage: (content) => sent.push(content),
  });

  const navigated = [];
  let editorText = "draft";
  const notifications = [];
  const ctx = {
    hasUI: true,
    isIdle: () => true,
    sessionManager: {
      getBranch: () => [
        { type: "custom_message", id: "c1", parentId: null, content: "cron report" },
        {
          type: "message",
          id: "u1",
          parentId: "c1",
          message: { role: "user", content: "try again" },
        },
      ],
    },
    navigateTree: async (targetId, options) => {
      navigated.push({ targetId, options });
      editorText = "try again";
      return { cancelled: false };
    },
    ui: {
      getEditorText: () => editorText,
      setEditorText: (text) => {
        editorText = text;
      },
      notify: (message, type) => notifications.push({ message, type }),
    },
  };

  await commands.get("retry").handler("", ctx);

  assert.deepEqual(navigated, [{ targetId: "u1", options: { summarize: false } }]);
  assert.equal(editorText, "draft");
  assert.deepEqual(sent, ["try again"]);
  assert.equal(notifications[0].type, "info");
});

test("retry supports retrying the root user message without a parentId", async () => {
  const commands = new Map();
  const sent = [];
  retry({
    registerCommand: (name, def) => commands.set(name, def),
    sendUserMessage: (content) => sent.push(content),
  });

  const navigated = [];
  const ctx = {
    hasUI: false,
    isIdle: () => true,
    sessionManager: {
      getBranch: () => [
        {
          type: "message",
          id: "root-user",
          parentId: null,
          message: { role: "user", content: "hello" },
        },
      ],
    },
    navigateTree: async (targetId) => {
      navigated.push(targetId);
      return { cancelled: false };
    },
    ui: { notify() {} },
  };

  await commands.get("retry").handler("", ctx);

  assert.deepEqual(navigated, ["root-user"]);
  assert.deepEqual(sent, ["hello"]);
});

test("codemode-pretty formats and highlights both single-line and multi-line JSON", () => {
  let resolver;
  codemodePretty({ registerToolRenderer: (fn) => (resolver = fn) });

  const theme = { fg: (role, text) => `<${role}>${text}</${role}>` };
  let rendered;
  const wrapped = resolver("codemode", () => ({
    renderResult(result) {
      rendered = result;
      return { render: () => [], invalidate() {} };
    },
  }));

  wrapped.renderResult(
    {
      content: [
        { type: "text", text: '{"a":1,"b":true}' },
        { type: "text", text: '{\n  "k": "v:1",\n  "n": null\n}' },
        { type: "text", text: "plain log line" },
      ],
    },
    { isPartial: false, expanded: true },
    theme,
    {},
  );

  assert.match(rendered.content[0].text, /<syntaxVariable>"a"<\/syntaxVariable>/);
  assert.match(rendered.content[0].text, /<syntaxNumber>1<\/syntaxNumber>/);
  assert.match(rendered.content[0].text, /<syntaxKeyword>true<\/syntaxKeyword>/);
  assert.match(rendered.content[1].text, /<syntaxVariable>"k"<\/syntaxVariable>/);
  assert.match(rendered.content[1].text, /<syntaxString>"v:1"<\/syntaxString>/);
  assert.match(rendered.content[1].text, /<syntaxKeyword>null<\/syntaxKeyword>/);
  assert.equal(rendered.content[2].text, "plain log line");
});

test("tuicr uses sequential execution, rejects rpc mode, and restores tui on failure", async () => {
  const tools = new Map();
  const commands = new Map();
  tuicr({
    registerTool: (tool) => tools.set(tool.name, tool),
    registerCommand: (name, def) => commands.set(name, def),
    sendUserMessage() {},
  });

  const tool = tools.get("tuicr");
  assert.equal(tool.executionMode, "sequential");

  await assert.rejects(
    tool.execute("id", {}, undefined, undefined, { mode: "rpc", hasUI: true, cwd: process.cwd() }),
    /interactive TUI mode/,
  );

  const missingDir = join(tmpdir(), `tuicr-missing-${Date.now()}`);
  await assert.rejects(
    tool.execute("id", { directory: missingDir }, undefined, undefined, {
      mode: "tui",
      hasUI: true,
      cwd: process.cwd(),
    }),
    /Directory does not exist/,
  );

  // Even when tuicr fails to spawn in a valid git repo, tui.start() must still run in finally.
  const repo = mkdtempSync(join(tmpdir(), "tuicr-repo-"));
  try {
    spawnSync("git", ["init"], { cwd: repo, stdio: "ignore" });
    let stopped = false;
    let started = false;
    const savedPath = process.env.PATH;
    try {
      await assert.rejects(
        tool.execute("id", {}, undefined, undefined, {
          mode: "tui",
          hasUI: true,
          cwd: repo,
          ui: {
            custom: async (factory) =>
              factory(
                {
                  stop: () => {
                    stopped = true;
                    // Hide tuicr from PATH right after git rev-parse succeeds.
                    process.env.PATH = "";
                  },
                  start: () => {
                    started = true;
                  },
                  requestRender() {},
                },
                {},
                {},
                () => {},
              ),
          },
        }),
        /tuicr is not installed/,
      );
    } finally {
      process.env.PATH = savedPath;
    }
    assert.equal(stopped, true);
    assert.equal(started, true);
  } finally {
    rmSync(repo, { recursive: true, force: true });
  }
});

test("lazygit reports a clear error for a missing directory", async () => {
  const tools = new Map();
  lazygit({
    registerTool: (tool) => tools.set(tool.name, tool),
    registerCommand() {},
  });

  const missingDir = join(tmpdir(), `lazygit-missing-${Date.now()}`);
  await assert.rejects(
    tools.get("lazygit").execute("id", { directory: missingDir }, undefined, undefined, {
      mode: "tui",
      hasUI: true,
      cwd: process.cwd(),
    }),
    /Directory does not exist/,
  );
});
