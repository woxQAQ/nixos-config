import { test } from "bun:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { startModelServer } from "./fixtures/model-server.mjs";
import subagents from "../extensions/subagent.ts";

function openSession(cwd) {
  const bus = new EventEmitter();
  const hooks = new Map();
  const tools = new Map();
  const notifications = [];
  const usages = [];
  const ctx = {
    cwd,
    hasUI: false,
    ui: { setStatus() {} },
    model: { provider: "fixture", id: "test" },
    isProjectTrusted: () => false,
    scopedModels: [{ model: { provider: "fixture", id: "test" } }],
    modelRegistry: { getAvailable: () => [] },
    sessionManager: { getSessionFile: () => join(cwd, "session") },
  };
  subagents({
    on: (name, handler) => hooks.set(name, handler),
    events: {
      on(name, handler) {
        bus.on(name, handler);
        return () => bus.off(name, handler);
      },
      emit: (...args) => bus.emit(...args),
    },
    registerTool: (tool) => tools.set(tool.name, tool),
    registerCommand() {},
    registerShortcut() {},
    registerToolRenderer() {},
    sendMessage: (message, options) => notifications.push({ message, options }),
    appendUsage: (record) => usages.push(record),
  });
  return {
    start: () => hooks.get("session_start")({}, ctx),
    close: () => hooks.get("session_shutdown")({}, ctx),
    run(action, args, signal) {
      return tools.get(`subagent_${action}`).execute("test", args, signal, undefined, ctx);
    },
    notifications,
    usages,
  };
}

test("parallel waits, opt-in delivery and evidence across attempts and sessions", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "subagent-attempts-"));
  const stopServer = startModelServer(cwd);
  let session = openSession(cwd);
  try {
    await session.start();
    const creation = await session.run("create", {
      tasks: [{ task: "fail" }, { task: "slow" }],
      notify: true,
    });
    const [failed, slow] = creation.details.created.map((task) => task.id);
    const ids = [failed, slow];
    // Wait for the observed tool result while both workers are held at the gate.
    const deadline = Date.now() + 4000;
    let snapshot;
    do {
      snapshot = await session.run("wait", { ids, until: "any", timeout_ms: 50 });
      assert.deepEqual(snapshot.structuredContent.pendingIds, ids);
      if (snapshot.details.results.every((r) => r.activity?.latest.exitCode === 1)) break;
      await delay(10);
    } while (Date.now() < deadline);
    assert.match(snapshot.content[0].text, /FAIL quota.*error, exit 1/);
    assert.deepEqual(readFileSync(join(cwd, "session-pids"), "utf8").trim().split("\n"), [
      String(process.pid),
      String(process.pid),
    ]);
    const any = session.run("wait", { ids, until: "any", timeout_ms: 3000 });
    writeFileSync(join(cwd, "fail"), "");
    const outcome = await any;
    assert.deepEqual(outcome.structuredContent.pendingIds, [slow]);
    assert.match(outcome.structuredContent.results[0].report, /write owned.ts \(ok/);
    assert.match(outcome.structuredContent.results[0].report, /FAIL quota/);
    assert.equal(session.notifications.length, 1);
    assert.equal(session.notifications[0].message.details.id, failed);
    assert.equal(session.notifications[0].options.triggerTurn, true);
    const aborted = await session.run("wait", { ids }, AbortSignal.abort());
    assert.deepEqual(aborted.details.pendingIds, [slow]);
    const all = session.run("wait", { ids, timeout_ms: 3000 });
    writeFileSync(join(cwd, "slow"), "");
    const done = await all;
    assert.deepEqual(done.details.pendingIds, []);
    assert.equal(done.structuredContent, done.content[0].text);
    assert.deepEqual(
      session.notifications.map((n) => n.message.details.id),
      ids,
    );
    await session.close();
    session = openSession(cwd);
    await session.start();
    const restored = await session.run("result", { ids: [failed] });
    assert.deepEqual(
      restored.details.results[0].activity,
      JSON.parse(JSON.stringify(outcome.details.results[0].activity)),
    );
    const retry = await session.run("retry", { ids: [failed] });
    assert.equal(retry.details.retried[0].attempt, 2);
    const second = await session.run("wait", { ids: [failed] });
    assert.equal(second.details.results[0].activity.writes.length, 1);
    assert.equal(session.notifications.length, 0);
    await session.run("retry", { ids: [failed], notify: true });
    await session.run("wait", { ids: [failed] });
    assert.equal(session.notifications[0].message.details.attempt, 3);
    const batch = await session.run("create", {
      tasks: [{ task: "hold1" }, { task: "hold2" }],
      notify: true,
    });
    const held = batch.details.created.map((row) => row.id);
    const pidFiles = ["hold1.pid", "hold2.pid"].map((name) => join(cwd, name));
    const bashDeadline = Date.now() + 3000;
    while (!pidFiles.every((file) => existsSync(file)) && Date.now() < bashDeadline)
      await delay(10);
    const pids = pidFiles.map((file) => Number(readFileSync(file, "utf8")));
    const notificationsBeforeDestroy = session.notifications.length;
    const duringDestroy = session.run("wait", { ids: held, until: "any", timeout_ms: 2000 });
    await session.run("destroy", { ids: [held[0]] });
    const destroyed = await duringDestroy;
    assert.deepEqual(destroyed.structuredContent.pendingIds, [held[1]]);
    assert.equal(destroyed.structuredContent.results[0].status, "destroyed");
    assert.equal(session.notifications.length, notificationsBeforeDestroy);
    assert.ok(session.usages.length > 0);
    assert.throws(() => process.kill(pids[0], 0), { code: "ESRCH" });
    await session.close();
    assert.throws(() => process.kill(pids[1], 0), { code: "ESRCH" });
  } finally {
    await session.close();
    await stopServer();
    rmSync(cwd, { recursive: true, force: true });
  }
}, 12000);

test("interrupted legacy attempt reconstructs completed operations from its transcript", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "subagent-legacy-"));
  const id = "sa-000000000001";
  const directory = join(cwd, "session.subagents", id);
  const session = openSession(cwd);
  try {
    mkdirSync(directory, { recursive: true });
    const now = Date.now();
    writeFileSync(
      join(directory, "1.json"),
      JSON.stringify({
        id,
        attempt: 1,
        task: "repair",
        cwd,
        model: "test",
        status: "running",
        startedAt: now,
        stderr: "",
        usage: { turns: 1, input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: 0 },
      }),
    );
    const messages = [
      {
        role: "assistant",
        content: [
          { type: "toolCall", id: "1", name: "write", arguments: { path: "observed.ts" } },
          { type: "toolCall", id: "2", name: "edit", arguments: { path: "proposed.ts" } },
        ],
      },
      {
        role: "toolResult",
        toolCallId: "1",
        toolName: "write",
        timestamp: now,
        isError: false,
        content: [],
      },
    ];
    writeFileSync(
      join(directory, "1.jsonl"),
      "\n" + messages.map((message) => JSON.stringify(message)).join("\n\n") + "\n\n",
    );
    await session.start();
    const result = await session.run("wait", { ids: [id, "unknown"], until: "any" });
    assert.equal(result.structuredContent.results[0].status, "interrupted");
    assert.deepEqual(result.structuredContent.unknown, ["unknown"]);
    assert.deepEqual(result.structuredContent.pendingIds, []);
    assert.match(result.content[0].text, /observed.ts/);
    assert.doesNotMatch(result.content[0].text, /proposed.ts/);
  } finally {
    await session.close();
    rmSync(cwd, { recursive: true, force: true });
  }
});
