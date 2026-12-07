import { test } from "bun:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import sessionRef from "../extensions/session-ref.ts";

// Pi invalidates every context getter after running the shutdown handlers.
function open(cwd, mode = "tui", { triggerCharacters = ["#"], sessionDir } = {}) {
  const handlers = new Map();
  let active = true;
  let provider;
  const warnings = [];
  const context = new Proxy(
    {
      cwd,
      mode,
      hasUI: mode === "tui",
      sessionManager: {
        getSessionId: () => "aaaaaaaa",
        getSessionDir: () => sessionDir,
      },
      ui: {
        addAutocompleteProvider(factory) {
          provider = factory({ triggerCharacters, getSuggestions: () => null });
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
    input: (text, source = "interactive") => handlers.get("input")({ text, source }, context),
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

test("ignores non-reference percent tokens, extension-sourced prompts, and preserves triggerCharacters", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "session-ref-"));
  const session = open(cwd, "tui", { triggerCharacters: ["#", "!"] });
  try {
    assert.deepEqual(session.provider.triggerCharacters, ["#", "!", "%"]);

    // URLs, format specifiers, dash ranges, and tokens with non-hex suffixes must not match.
    for (const text of [
      "open https://example.com/path%2Fdev",
      'printf "%010d"',
      "progress 50%-100%",
      "literal %---- here",
      "token %deadbeefXYZ",
    ]) {
      assert.deepEqual(await session.input(text), { action: "continue" }, text);
    }
    assert.deepEqual(session.warnings, []);

    // Extension-sourced messages (e.g. /retry, /review, subagent tasks) must pass through untouched.
    assert.deepEqual(await session.input("printf 100%% %deadbeef", "extension"), {
      action: "continue",
    });
    assert.deepEqual(session.warnings, []);
  } finally {
    session.close();
    rmSync(cwd, { recursive: true, force: true });
  }
});
