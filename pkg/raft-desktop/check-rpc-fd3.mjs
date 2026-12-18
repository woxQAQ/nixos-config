import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { createInterface } from "node:readline";

const piBin = process.argv[2];
assert.ok(piBin, "expected path to raft-pi binary");

const dir = mkdtempSync(path.join(tmpdir(), "oar-pi-rpc-check-"));
try {
  const ext = path.join(dir, "extension.mjs");
  const envReport = path.join(dir, "env.json");
  writeFileSync(
    ext,
    [
      'import { writeFileSync } from "node:fs";',
      'import { Socket } from "node:net";',
      'import { createInterface } from "node:readline";',
      "export default async function () {",
      `  writeFileSync(${JSON.stringify(envReport)}, JSON.stringify({`,
      "    bunOptions: process.env.BUN_OPTIONS ?? null,",
      "    prevMarker: process.env.RAFT_PI_PREV_BUN_OPTIONS ?? null,",
      "  }));",
      "  const keys = new Socket({ fd: 3, readable: true, writable: true });",
      "  keys.unref();",
      "  const acks = createInterface({ input: keys, crlfDelay: Infinity });",
      "  const exchange = (payload) => new Promise((resolve, reject) => {",
      '    keys.once("error", reject);',
      '    acks.once("close", () => reject(new Error("Pi RPC credential pipe closed before acknowledgment")));',
      '    acks.once("line", (line) => { keys.unref(); resolve(line); });',
      "    keys.ref();",
      '    keys.write(JSON.stringify(payload) + "\\n");',
      "  });",
      '  const cfg = JSON.parse(await exchange({ type: "config" }));',
      '  if (!cfg.ok) throw new Error("missing config ack");',
      '  const keyAck = await exchange("secret-key");',
      '  if (keyAck !== "ok") throw new Error("missing key ack");',
      "}",
    ].join("\n"),
  );

  const env = { ...process.env, OAR_PI_RPC_DIRECTORY: dir };
  delete env.BUN_OPTIONS;
  delete env.RAFT_PI_PREV_BUN_OPTIONS;

  const child = spawn(
    piBin,
    ["--mode", "rpc", "--no-session", "--offline", "--no-mcp", "-e", ext],
    {
      stdio: ["pipe", "pipe", "pipe", "overlapped"],
      env,
    },
  );
  const keyPipe = child.stdio[3];
  const keyLines = createInterface({ input: keyPipe, crlfDelay: Infinity });
  keyLines.on("line", (line) => {
    const msg = JSON.parse(line);
    if (typeof msg === "object" && msg?.type === "config") {
      keyPipe.write(JSON.stringify({ ok: true }) + "\n");
    } else if (msg === "secret-key") {
      keyPipe.write("ok\n");
    }
  });

  const outLines = createInterface({ input: child.stdout, crlfDelay: Infinity });
  let stderr = "";
  child.stderr.on("data", (chunk) => {
    stderr += chunk;
  });

  const response = await new Promise((resolve, reject) => {
    child.once("exit", (code) => reject(new Error(`pi exited early (${code}): ${stderr}`)));
    outLines.on("line", (line) => {
      const msg = JSON.parse(line);
      if (msg.type === "response" && msg.command === "get_state") resolve(msg);
    });
    child.stdin.write(JSON.stringify({ id: "check-0", type: "get_state" }) + "\n");
  });
  assert.equal(response.success, true);
  assert.deepEqual(JSON.parse(readFileSync(envReport, "utf8")), {
    bunOptions: null,
    prevMarker: null,
  });

  const exitCode = await new Promise((resolve) => {
    child.once("exit", (code) => resolve(code));
    child.stdin.end();
  });
  assert.equal(exitCode, 0, `expected clean exit on stdin EOF, got ${exitCode}: ${stderr}`);
} finally {
  rmSync(dir, { recursive: true, force: true });
}
