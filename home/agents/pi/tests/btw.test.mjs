import { test } from "bun:test";
import assert from "node:assert/strict";
import { initTheme } from "../extensions/node_modules/@earendil-works/pi-coding-agent/dist/index.js";
import btw from "../extensions/btw.ts";

function reply({ text = "answer", stopReason = "stop", output = 20 } = {}) {
  return {
    role: "assistant",
    content: [{ type: "text", text }],
    usage: {
      input: 100,
      output,
      cacheRead: 0,
      cacheWrite: 0,
      totalTokens: 100 + output,
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0.0012 },
    },
    stopReason,
  };
}

/** A session that records what the aside asks the model and what it stores. */
function open(branch, respond = reply, { mode = "print", hasUI = false, custom } = {}) {
  const commands = new Map();
  const renderers = new Map();
  const entries = [];
  const usages = [];
  const notifications = [];
  const requests = [];

  btw({
    registerCommand: (name, options) => commands.set(name, options),
    registerEntryRenderer: (type, renderer) => renderers.set(type, renderer),
    appendEntry: (customType, data) => entries.push({ customType, data }),
    appendUsage: (record) => usages.push(record),
  });

  const ctx = {
    mode,
    hasUI,
    model: { provider: "test-provider", id: "test-model" },
    modelRegistry: {
      complete: async (_model, context, options) => {
        requests.push(context);
        return respond(options);
      },
    },
    sessionManager: { getBranch: () => branch },
    ui: {
      notify: (message, type) => notifications.push({ message, type }),
      custom: custom ?? (async () => undefined),
    },
  };

  return {
    rendererFor: (type) => renderers.get(type),
    entries,
    usages,
    notifications,
    requests,
    run: (args) => commands.get("btw").handler(args, ctx),
  };
}

const message = (role, content, extra = {}) => ({
  type: "message",
  message: { role, content, ...extra },
});

test("the aside reads the conversation as a reference tail and stores the answer out of context", async () => {
  const session = open([
    message("user", "为什么这个查询慢？"),
    message("assistant", [{ type: "text", text: "先看执行计划。" }]),
    message("toolResult", [{ type: "text", text: "tool output must stay out" }], {
      toolName: "bash",
    }),
    { type: "custom", customType: "btw", data: { answer: "earlier aside must stay out" } },
    message("assistant", [{ type: "text", text: "partial reply" }], { stopReason: "error" }),
  ]);

  await session.run("顺便问下：索引该怎么建");

  assert.equal(session.requests.length, 1);
  const [request] = session.requests;
  assert.equal(request.messages.length, 1);

  const prompt = request.messages[0].content.map((part) => part.text).join("\n");
  assert.match(prompt, /User: 为什么这个查询慢？/);
  assert.match(prompt, /Assistant: 先看执行计划。/);
  assert.match(prompt, /<question>\n顺便问下：索引该怎么建\n<\/question>/);
  assert.doesNotMatch(prompt, /tool output must stay out/);
  assert.doesNotMatch(prompt, /earlier aside must stay out/);
  assert.doesNotMatch(prompt, /partial reply/);

  assert.equal(session.entries.length, 1);
  const [entry] = session.entries;
  assert.equal(entry.customType, "btw");
  assert.equal(entry.data.question, "顺便问下：索引该怎么建");
  assert.equal(entry.data.answer, "answer");
  assert.equal(entry.data.model, "test-provider/test-model");
  assert.equal(entry.data.tailMessages, 2);
  assert.equal(entry.data.usage.cost, 0.0012);
  // Nothing reached the conversation itself: the module has no way to send a
  // user message, so a regression there would surface as a thrown error above.
  assert.deepEqual(session.notifications, []);
});

test("a long conversation is trimmed to its most recent exchange", async () => {
  const branch = Array.from({ length: 40 }, (_, index) =>
    message("user", `${index === 0 ? "oldest marker" : `turn ${index}`} ${"x".repeat(400)}`),
  );
  const session = open(branch);

  await session.run("最近在聊什么");

  const prompt = session.requests[0].messages[0].content.map((part) => part.text).join("\n");
  assert.doesNotMatch(prompt, /oldest marker/);
  assert.match(prompt, /turn 39/);
  assert.ok(prompt.length < 10_000, `tail is bounded, got ${prompt.length} chars`);
});

test("no question, no answer, no entry", async () => {
  const session = open([]);

  await session.run("   ");

  assert.equal(session.requests.length, 0);
  assert.equal(session.entries.length, 0);
  assert.equal(session.notifications[0].type, "warning");
});

test("a cancelled request leaves nothing behind", async () => {
  const session = open([], () => reply({ stopReason: "aborted" }));

  await session.run("顺便问下");

  assert.equal(session.entries.length, 0);
  assert.equal(session.notifications[0].message, "/btw: cancelled");
});

test("rpc mode runs without ui.custom and records usage", async () => {
  let customCalled = false;
  const session = open([], reply, {
    mode: "rpc",
    hasUI: true,
    custom: async () => {
      customCalled = true;
      return undefined;
    },
  });

  await session.run("what is this?");

  assert.equal(customCalled, false);
  assert.equal(session.entries.length, 1);
  assert.equal(session.usages.length, 1);
  assert.equal(session.usages[0].kind, "btw");
  assert.equal(session.usages[0].provider, "test-provider");
  assert.equal(session.usages[0].model, "test-model");
});

test("an AbortError on tui cancellation reports info cancelled instead of error", async () => {
  initTheme();
  const session = open(
    [],
    async ({ signal }) => {
      await new Promise((_resolve, reject) => {
        signal.addEventListener("abort", () => reject(new DOMException("Aborted", "AbortError")));
      });
    },
    {
      mode: "tui",
      hasUI: true,
      custom: async (factory) => {
        let resolveDone;
        const done = (value) => resolveDone(value);
        const result = new Promise((resolve) => {
          resolveDone = resolve;
        });
        const theme = { fg: (_c, t) => t };
        const loader = factory({ requestRender() {} }, theme, {}, done);
        loader.handleInput("\x1b");
        return result;
      },
    },
  );

  await session.run("cancel me");

  assert.equal(session.entries.length, 0);
  assert.deepEqual(session.notifications, [{ message: "/btw: cancelled", type: "info" }]);
});
