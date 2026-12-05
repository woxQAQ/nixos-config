import { test } from "bun:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import sessionRef from "../extensions/session-ref.ts";

// Pi invalidates every context getter after running the shutdown handlers.
function open(cwd, mode = "tui") {
  const handlers = new Map();
  let active = true;
  let provider;
  const warnings = [];
  const context = new Proxy(
    {
      cwd,
      mode,
      hasUI: mode === "tui",
      sessionManager: { getSessionId: () => "aaaaaaaa" },
      ui: {
        addAutocompleteProvider(factory) {
          provider = factory({ getSuggestions: () => null });
        },
        notify: (message) => warnings.push(message),
      },
    },
    {
      get(target, key) {
        assert.ok(active, `stale ctx.${String(key)}`);
        return target[key];
      },
    },
  );
  sessionRef({ on: (event, handler) => handlers.set(event, handler) });
  handlers.get("session_start")({}, context);
  return {
    get provider() {
      return provider;
    },
    warnings,
    input: (text) => handlers.get("input")({ text }, context),
    close() {
      handlers.get("session_shutdown")?.({ reason: "reload" }, context);
      active = false;
    },
  };
}

test("reload while % completion and prompt expansion are scanning", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "session-ref-"));
  try {
    const old = open(cwd);
    const args = [["%"], 0, 1, { signal: new AbortController().signal }];
    const suggestion = old.provider.getSuggestions(...args);
    const input = old.input("inspect %deadbeef");
    old.close();
    const next = open(cwd);
    try {
      assert.equal(await suggestion, null);
      assert.deepEqual(await input, { action: "continue" });
      assert.equal(await old.provider.getSuggestions(...args), null);
      assert.deepEqual(old.warnings, []);
      await next.input("inspect %deadbeef");
      assert.equal(next.warnings.length, 1);
    } finally {
      next.close();
    }
  } finally {
    rmSync(cwd, { recursive: true, force: true });
  }
});

test("a headless session can expand input without an editor provider", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "session-ref-"));
  const session = open(cwd, "print");
  try {
    assert.equal(session.provider, undefined);
    assert.deepEqual(await session.input("use 10%%"), { action: "transform", text: "use 10%" });
    await session.input("inspect %deadbeef");
    assert.equal(session.warnings.length, 1);
  } finally {
    session.close();
    rmSync(cwd, { recursive: true, force: true });
  }
});
