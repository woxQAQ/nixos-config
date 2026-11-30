import { existsSync } from "node:fs";
import { setTimeout as delay } from "node:timers/promises";

function emit(event) {
  process.stdout.write(`${JSON.stringify(event)}\n`);
}

process.stdin.once("data", async (data) => {
  const task = JSON.parse(data).message.slice("Task: ".length);
  // Complete parallel calls out of dispatch order. The read must not displace
  // the evidence of the edit, and the shell result belongs to its own command.
  for (const [toolName, args] of [
    ["edit", { path: "owned.ts" }],
    ["bash", { command: "go test ./quota" }],
    ["read", { path: "README.md" }],
  ]) {
    emit({ type: "tool_execution_start", toolCallId: toolName, toolName, args });
  }
  for (const toolName of ["edit", "read", "bash"]) {
    const result =
      toolName === "bash"
        ? { structuredContent: { exit_code: 1 }, content: [{ type: "text", text: "FAIL quota" }] }
        : {};
    emit({
      type: "tool_execution_end",
      toolCallId: toolName,
      toolName,
      result,
      isError: toolName === "bash",
    });
  }
  while (!existsSync(task)) await delay(20);
  if (task === "fail") process.exit(2);
  emit({ type: "agent_settled", aborted: false });
});
