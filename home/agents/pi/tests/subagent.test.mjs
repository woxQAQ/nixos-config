import { test } from "bun:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { startModelServer } from "./fixtures/model-server.mjs";
import subagents from "../extensions/subagent.ts";
import {
  SUBAGENT_FINISHED_CHANNEL,
  SUBAGENT_SERVICE_CHANNEL,
} from "../extensions/lib/subagent-bus.ts";
import { createSubagentCoordinator } from "../extensions/lib/subagent-core.ts";
import { MemorySubagentStore } from "../extensions/lib/subagent-store.ts";

function openSession(cwd) {
  const bus = new EventEmitter();
  const hooks = new Map();
  const tools = new Map();
  const notifications = [];
  const usages = [];
  const finished = [];
  bus.on(SUBAGENT_FINISHED_CHANNEL, (event) => finished.push(event));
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
    ctx,
    start: () => hooks.get("session_start")({}, ctx),
    close: () => hooks.get("session_shutdown")({}, ctx),
    requestBusService() {
      let service;
      bus.emit(SUBAGENT_SERVICE_CHANNEL, (replied) => {
        service = replied;
      });
      return service;
    },
    run(action, args, signal) {
      return tools.get(`subagent_${action}`).execute("test", args, signal, undefined, ctx);
    },
    notifications,
    usages,
    finished,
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

test("restarting a session on the same extension instance keeps bus and notify symmetric", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "subagent-restart-"));
  const stopServer = startModelServer(cwd);
  const session = openSession(cwd);
  try {
    await session.start();
    const bus1 = session.requestBusService();
    assert.ok(bus1, "bus service is available while session is open");

    // Bus dispatch must not consume subagent_create's one-shot model list injection.
    writeFileSync(join(cwd, "bus-task"), "");
    const busCreated = bus1.create([{ task: "bus-task" }], session.ctx);
    assert.equal(busCreated.created.length, 1);
    await session.run("wait", { ids: [busCreated.created[0].id], timeout_ms: 3000 });

    writeFileSync(join(cwd, "tool-task-1"), "");
    const tool1 = await session.run("create", {
      tasks: [{ task: "tool-task-1" }],
      notify: true,
    });
    assert.match(tool1.content[0].text, /Available models/);
    await session.run("wait", { ids: [tool1.details.created[0].id], timeout_ms: 3000 });
    assert.equal(session.notifications.length, 1);

    // Shutdown unsubscribes the bus cleanly.
    await session.close();
    assert.equal(session.requestBusService(), undefined);

    // Starting a second session on the SAME extension instance restores both bus and notify.
    await session.start();
    assert.ok(session.requestBusService());
    writeFileSync(join(cwd, "tool-task-2"), "");
    const tool2 = await session.run("create", {
      tasks: [{ task: "tool-task-2" }],
      notify: true,
    });
    assert.match(tool2.content[0].text, /Available models/);
    await session.run("wait", { ids: [tool2.details.created[0].id], timeout_ms: 3000 });
    assert.equal(session.notifications.length, 2);
    assert.equal(session.notifications[1].message.details.id, tool2.details.created[0].id);
  } finally {
    await session.close();
    await stopServer();
    rmSync(cwd, { recursive: true, force: true });
  }
}, 12000);

test("coordinator enforces cross-runtime reserve conflicts, model strictness, and destroy-during-wait", async () => {
  const sharedStore = new MemorySubagentStore();
  const events = [];
  const gates = new Map();

  const scriptedRunner = async (record, _parent, signal, onEvent) => {
    onEvent({
      type: "tool_execution_start",
      toolCallId: "c1",
      toolName: "bash",
      args: { command: `run ${record.task}` },
    });
    await new Promise((resolve) => {
      if (signal.aborted) {
        resolve();
        return;
      }
      signal.addEventListener(
        "abort",
        () => {
          onEvent({ type: "agent_settled", aborted: true });
          resolve();
        },
        { once: true },
      );
      gates.set(`${record.id}#${record.attempt}`, resolve);
    });
  };

  const ctx = {
    cwd: "/tmp/repo",
    availableModels: ["acme/alpha-1", "acme/alpha-2", "beta/gamma"],
    inheritedModel: "beta/gamma",
    isProjectTrusted: () => false,
  };

  const runtimeA = createSubagentCoordinator({ store: sharedStore, runner: scriptedRunner });
  const runtimeB = createSubagentCoordinator({ store: sharedStore, runner: scriptedRunner });
  runtimeA.subscribe((e) => events.push(e));

  try {
    // Unknown or ambiguous models fail without silent fallback.
    const invalid = runtimeA.create(
      [
        { task: "ambiguous", model: "alpha" },
        { task: "unknown", model: "nonexistent" },
      ],
      ctx,
    );
    assert.equal(invalid.created.length, 0);
    assert.equal(invalid.failures.length, 2);
    assert.match(invalid.failures[0], /Ambiguous model/);
    assert.match(invalid.failures[1], /Unknown model/);

    const { created } = runtimeA.create(
      [
        { task: "first", model: "beta/gamma" },
        { task: "second", model: "beta/gamma" },
      ],
      ctx,
      { notify: true },
    );
    const [id1, id2] = created.map((c) => c.id);

    // Another runtime sees the live attempt as running (same live OS pid) and cannot destroy it.
    runtimeB.sync();
    assert.equal(runtimeB.get(id1)?.status, "running");
    assert.match(runtimeB.destroy([id1]).failures[0], /outside this Pi runtime/);

    // Destroy during until="any" wait wakes immediately, suppresses notify, and emits bus finished.
    const waiting = runtimeA.wait([id1, id2], { until: "any", timeoutMs: 2000 });
    const destroyed = runtimeA.destroy([id1]);
    assert.deepEqual(destroyed.destroyed, [id1]);

    const batch = await waiting;
    assert.deepEqual(batch.pendingIds, [id2]);
    assert.equal(batch.results[0].status, "destroyed");

    const finished = events.filter((e) => e.type === "finished" && e.event.id === id1);
    assert.equal(finished.length, 1);
    assert.equal(finished[0].event.status, "destroyed");
    assert.equal(finished[0].notifyRequested, false);

    // Cross-runtime retry race on an interrupted attempt: exactly one runtime wins the reserve.
    const deadId = "sa-00000000cafe";
    sharedStore.reserveId(deadId);
    sharedStore.save(
      {
        id: deadId,
        attempt: 1,
        task: "interrupted-work",
        model: "beta/gamma",
        modelArg: "beta/gamma",
        cwd: ctx.cwd,
        status: "running",
        startedAt: Date.now() - 5_000,
        usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: 0, turns: 0 },
      },
      "reserve",
    );
    runtimeA.sync();
    runtimeB.sync();
    assert.equal(runtimeA.get(deadId)?.status, "interrupted");
    assert.equal(runtimeB.get(deadId)?.status, "interrupted");

    // Retry fails when original model is no longer in availableModels.
    const unavailableRetry = runtimeA.retry([deadId], {
      ...ctx,
      availableModels: ["acme/alpha-1"],
    });
    assert.equal(unavailableRetry.retried.length, 0);
    assert.match(unavailableRetry.failures[0], /unavailable/);

    const retryA = runtimeA.retry([deadId], ctx);
    assert.equal(retryA.retried.length, 1);
    assert.equal(retryA.retried[0].attempt, 2);

    // Sequential retry on another runtime sees attempt #2 already running via syncHandle.
    const retryB = runtimeB.retry([deadId], ctx);
    assert.equal(retryB.retried.length, 0);
    assert.match(retryB.failures[0], /is running/);

    // True TOCTOU race: if a racing runtime still read attempt #1 before reserve, atomic reserve rejects it.
    const staleAttempt1 = {
      id: deadId,
      attempt: 1,
      task: "interrupted-work",
      model: "beta/gamma",
      modelArg: "beta/gamma",
      cwd: ctx.cwd,
      status: "running",
      startedAt: Date.now() - 5_000,
      usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: 0, turns: 0 },
    };
    const racingStore = {
      ids: () => sharedStore.ids(),
      reserveId: (id) => sharedStore.reserveId(id),
      latest: (id) => (id === deadId ? staleAttempt1 : sharedStore.latest(id)),
      save: (record, mode) => sharedStore.save(record, mode),
      appendMessage: (ref, msg) => sharedStore.appendMessage(ref, msg),
      messages: (ref) => sharedStore.messages(ref),
    };
    const runtimeC = createSubagentCoordinator({ store: racingStore, runner: scriptedRunner });
    try {
      const raceRetry = runtimeC.retry([deadId], ctx);
      assert.equal(raceRetry.retried.length, 0);
      assert.match(raceRetry.failures[0], /changed in another Pi runtime/);
    } finally {
      await runtimeC.close();
    }
  } finally {
    await runtimeA.close();
    await runtimeB.close();
  }
});

test("mid-run storage failure aborts the attempt while preserving in-memory output", async () => {
  const backing = new MemorySubagentStore();
  let failAppend = false;
  const flakyStore = {
    ids: () => backing.ids(),
    reserveId: (id) => backing.reserveId(id),
    latest: (id) => backing.latest(id),
    save: (record, mode) => backing.save(record, mode),
    messages: (ref) => backing.messages(ref),
    appendMessage(ref, message) {
      if (failAppend) throw new Error("ENOSPC: disk full");
      backing.appendMessage(ref, message);
    },
  };

  const runner = async (_record, _parent, _signal, onEvent) => {
    failAppend = true;
    onEvent({
      type: "message_end",
      message: {
        role: "assistant",
        provider: "fixture",
        model: "test",
        stopReason: "stop",
        content: [{ type: "text", text: "preserved partial answer" }],
        usage: {
          input: 10,
          output: 5,
          cacheRead: 0,
          cacheWrite: 0,
          cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0.001 },
        },
        timestamp: Date.now(),
      },
    });
  };

  const coordinator = createSubagentCoordinator({ store: flakyStore, runner });
  const ctx = {
    cwd: "/tmp/repo",
    availableModels: ["fixture/test"],
    inheritedModel: "fixture/test",
    isProjectTrusted: () => false,
  };
  try {
    const { created } = coordinator.create([{ task: "write-heavy" }], ctx);
    const id = created[0].id;
    const waited = await coordinator.wait([id], { timeoutMs: 2000 });
    assert.equal(waited.results[0].status, "failed");
    assert.match(waited.results[0].error ?? "", /ENOSPC: disk full/);
    assert.equal(waited.results[0].output, "preserved partial answer");
    assert.equal(coordinator.readMessages(id).length, 1);
  } finally {
    await coordinator.close();
  }
});
