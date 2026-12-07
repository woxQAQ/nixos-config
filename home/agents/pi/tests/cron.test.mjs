import { test } from "bun:test";
import assert from "node:assert/strict";
import cronExtension from "../extensions/cron.ts";
import { parseCronExpression } from "../extensions/lib/cron-expr.ts";
import { resolveModel, resolveModelToken } from "../extensions/lib/model-choice.ts";
import { SUBAGENT_SERVICE_CHANNEL } from "../extensions/lib/subagent-bus.ts";

/**
 * An extension host that records what the cron extension registers and answers
 * its request for the live subagent registry, so tool calls run end to end
 * without a session, a model, or a real subagent.
 */
function open() {
  const tools = new Map();
  const commands = new Map();
  const listeners = new Map();
  const sentMessages = [];
  const notifications = [];
  const spawned = [];

  function on(channel, handler) {
    if (!listeners.has(channel)) listeners.set(channel, new Set());
    listeners.get(channel).add(handler);
    return () => listeners.get(channel)?.delete(handler);
  }

  const pi = {
    events: {
      on,
      emit: (channel, data) => listeners.get(channel)?.forEach((handler) => handler(data)),
    },
    on,
    registerCommand: (name, options) => commands.set(name, options),
    registerTool: (tool) => tools.set(tool.name, tool),
    sendMessage: (message) => {
      sentMessages.push(message.content);
      notifications.push(message.content);
    },
  };

  cronExtension(pi);

  on(SUBAGENT_SERVICE_CHANNEL, (reply) => {
    reply({
      create: (specs) =>
        specs.reduce(
          (result, spec) => {
            const id = `sub-${spawned.length + 1}`;
            spawned.push(spec);
            result.created.push({ id, model: spec.model ?? "session", task: spec.task, cwd: "." });
            return result;
          },
          { created: [], failures: [] },
        ),
    });
  });

  const ctx = {
    hasUI: false,
    scopedModels: [],
    modelRegistry: { getAvailable: () => [{ provider: "test", id: "model" }] },
    ui: { notify: (message) => notifications.push(message), setWidget() {}, setStatus() {} },
  };

  return {
    spawned,
    sentMessages,
    notifications,
    run: async (name, params) => {
      const result = await tools.get(name).execute("call", params, undefined, undefined, ctx);
      let isError = false;
      for (const handler of listeners.get("tool_result") ?? []) {
        const hook = handler({ toolName: name, details: result.details });
        if (hook?.isError) isError = true;
      }
      return { text: result.content[0].text, details: result.details, isError };
    },
    command: (args) => commands.get("cron").handler(args, ctx),
  };
}

/** Local wall clock, which is what a cron expression is read against. */
const fields = (timestamp) => {
  const date = new Date(timestamp);
  return { hour: date.getHours(), minute: date.getMinutes(), second: date.getSeconds() };
};

test("an hour range that wraps past midnight fires only inside its window", async () => {
  const cron = open();
  const created = await cron.run("cron_create", {
    prompt: "nightly check",
    schedule: "0 18-23,0-9 * * *",
  });

  assert.equal(created.details.isError, false);
  const fires = created.details.nextFires;
  assert.equal(fires.length, 3);
  for (const fire of fires) {
    const { hour, minute } = fields(fire);
    assert.ok(hour >= 18 || hour <= 9, `hour ${hour} is outside 18-23,0-9`);
    assert.equal(minute, 0);
  }
  // Hourly through the window; the gap across the 09:00 → 18:00 desert is longer.
  for (let index = 1; index < fires.length; index++) {
    const previous = fields(fires[index - 1]).hour;
    const gap = fires[index] - fires[index - 1];
    assert.equal(gap, previous === 9 ? 9 * 3_600_000 : 3_600_000);
  }
  // A wall-clock schedule waits for its next match instead of running on creation.
  assert.equal(cron.spawned.length, 0);
});

test("a range written backwards is refused, with the wrapped spelling in the message", async () => {
  const cron = open();
  const created = await cron.run("cron_create", { prompt: "nightly", schedule: "0 18-9 * * *" });

  assert.equal(created.details.isError, true);
  assert.match(created.text, /runs backwards/);
  assert.match(created.text, /18-23,0-9/);
  assert.equal(cron.spawned.length, 0);
});

test("a seconds-prefixed expression is refused instead of silently losing a field", async () => {
  const cron = open();
  const created = await cron.run("cron_create", {
    prompt: "nightly",
    schedule: "0 0 18-23,0-9 * * *",
  });

  assert.equal(created.details.isError, true);
  assert.match(created.text, /seconds-prefixed/);
});

test("a schedule that cannot fire is refused", async () => {
  const cron = open();
  const created = await cron.run("cron_create", { prompt: "never", schedule: "0 0 30 2 *" });

  assert.equal(created.details.isError, true);
  assert.match(created.text, /never fires/);
});

test("an interval keeps running from creation, so the first iteration starts at once", async () => {
  const cron = open();
  const created = await cron.run("cron_create", { prompt: "poll", schedule: "30m" });

  assert.equal(created.details.isError, false);
  assert.equal(cron.spawned.length, 1);
  assert.match(cron.spawned[0].task, /^poll/);
});

test("a cron job is steered to its next match by cron_update", async () => {
  const cron = open();
  const created = await cron.run("cron_create", { prompt: "digest", schedule: "@daily" });
  const updated = await cron.run("cron_update", {
    id: created.details.jobId,
    schedule: "0 18-23,0-9 * * *",
  });

  assert.equal(updated.details.isError, false);
  const { hour } = fields(updated.details.nextFires[0]);
  assert.ok(hour >= 18 || hour <= 9);
});

test("the command path takes a cron expression and keeps a multi-line prompt intact", async () => {
  const cron = open();
  await cron.command("cron:*/10 * * * *\nfirst line\nsecond line");

  const listed = await cron.run("cron_list", {});
  assert.equal(listed.details.jobs.length, 1);
  assert.equal(listed.details.jobs[0].prompt, "first line\nsecond line");
  assert.equal(listed.details.jobs[0].schedule, "*/10 * * * *");
});

test("the command path reports both schedules it understands when given neither", async () => {
  const cron = open();
  await cron.command("do something every so often");

  assert.equal(cron.spawned.length, 0);
  assert.match(cron.notifications.at(-1), /Unrecognised schedule/);
});

test("command prompts starting with three-letter words or model names are not misread as six-field cron", async () => {
  const cron = open();
  await cron.command("0 9 * * * run tests");
  await cron.command("0 9 * * * fix build");
  await cron.command("0 9 * * * gpt-5 check status");

  const listed = await cron.run("cron_list", {});
  assert.equal(listed.details.jobs.length, 3);
  assert.deepEqual(
    listed.details.jobs.map((j) => j.prompt),
    ["run tests", "fix build", "gpt-5 check status"],
  );
});

test("ambiguous six-field cron hint preserves the five-field expression in its cron: suggestion", async () => {
  const cron = open();
  await cron.command("0 9 * * * sun check status");

  const listed = await cron.run("cron_list", {});
  assert.equal(listed.details.jobs.length, 0);
  assert.match(cron.notifications.at(-1), /"cron:0 9 \* \* \*"/);
});

test("cron_update validates atomically, preserves the job on unfireable schedule, and marks isError", async () => {
  const cron = open();
  const created = await cron.run("cron_create", { prompt: "original", schedule: "@daily" });
  const id = created.details.jobId;

  const badSchedule = await cron.run("cron_update", { id, schedule: "0 0 30 2 *" });
  assert.equal(badSchedule.isError, true);
  assert.equal(badSchedule.details.isError, true);

  const badModel = await cron.run("cron_update", {
    id,
    prompt: "mutated",
    schedule: "@hourly",
    model: "does-not-exist",
  });
  assert.equal(badModel.isError, true);

  const listed = await cron.run("cron_list", {});
  assert.equal(listed.details.jobs.length, 1);
  assert.equal(listed.details.jobs[0].prompt, "original");
  assert.equal(listed.details.jobs[0].schedule, "@daily");
});

test("unfireable /cron command does not trigger an LLM turn", async () => {
  const cron = open();
  await cron.command("0 0 30 2 * never");

  assert.equal(cron.sentMessages.length, 0);
  assert.match(cron.notifications.at(-1), /never fires/);
});

test("cron-expr rejects extra hyphens, avoids Sunday leakage on steps, and marks */n restricted", () => {
  assert.equal(parseCronExpression("0 0 * * 1-2-3").ok, false);

  const stepped = parseCronExpression("0 0 * * 1/2");
  assert.equal(stepped.ok, true);
  assert.deepEqual([...stepped.spec.daysOfWeek].sort(), [1, 3, 5]);

  const domStep = parseCronExpression("0 0 */2 * MON");
  assert.equal(domStep.ok, true);
  assert.equal(domStep.spec.dayOfMonthRestricted, true);
  assert.equal(domStep.spec.dayOfWeekRestricted, true);
});

test("model-choice rejects empty queries and does not substring-match slash tokens in commands", () => {
  assert.equal(resolveModel(["test/model"], "   ").ok, false);
  assert.equal(resolveModelToken(["test/model"], "test/"), undefined);
  assert.equal(resolveModelToken(["test/model"], "t/m"), undefined);
  assert.equal(resolveModelToken(["test/model"], "test/model"), "test/model");
  assert.equal(
    resolveModelToken(["openrouter/anthropic/claude-sonnet-4-5"], "anthropic/claude-sonnet-4-5"),
    "openrouter/anthropic/claude-sonnet-4-5",
  );
});
