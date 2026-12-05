import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

// Drive the real SDK through a local OpenAI-compatible endpoint. A file gate
// lets the parent decide exactly when each independent conversation can finish.
export function startModelServer(cwd) {
  const agentDir = join(cwd, "agent");
  mkdirSync(join(agentDir, "extensions"), { recursive: true });
  writeFileSync(
    join(agentDir, "extensions", "pid.ts"),
    `
    import { appendFileSync } from 'node:fs';
    import { join } from 'node:path';
    export default pi => pi.on('session_start', (_event, ctx) => {
      appendFileSync(join(ctx.cwd, 'session-pids'), process.pid + '\\n');
    });
  `,
  );
  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(request) {
      const { messages } = await request.json();
      const user = messages.find((m) => m.role === "user");
      const text = typeof user.content === "string" ? user.content : user.content[0].text;
      const task = text.slice("Task: ".length);
      const turn = messages.filter((m) => m.role === "tool").length;
      let delta;
      let finish;
      if (turn < 2) {
        const name = task.startsWith("hold") || turn === 1 ? "bash" : "write";
        const args =
          task === "hold1" || task === "hold2"
            ? { command: `echo $$ > ${task}.pid; exec sleep 60` }
            : name === "write"
              ? { path: "owned.ts", content: "fixture" }
              : { command: "echo 'FAIL quota'; exit 1" };
        delta = {
          role: "assistant",
          tool_calls: [
            {
              index: 0,
              id: `call_${turn}`,
              type: "function",
              function: { name, arguments: JSON.stringify(args) },
            },
          ],
        };
        finish = "tool_calls";
      } else {
        while (!existsSync(join(cwd, task)) && !request.signal.aborted) await delay(10);
        if (task === "fail")
          return Response.json({ error: { message: "fixture failure" } }, { status: 400 });
        delta = { role: "assistant", content: "finished" };
        finish = "stop";
      }
      const chunks = [
        { delta, finish_reason: null },
        { delta: {}, finish_reason: finish },
      ].map(
        (choice) =>
          "data: " +
          JSON.stringify({
            id: "fixture",
            object: "chat.completion.chunk",
            model: "test",
            choices: [{ index: 0, ...choice }],
          }) +
          "\n\n",
      );
      return new Response(chunks.join("") + "data: [DONE]\n\n", {
        headers: { "Content-Type": "text/event-stream" },
      });
    },
  });
  writeFileSync(
    join(agentDir, "models.json"),
    JSON.stringify({
      providers: {
        fixture: {
          api: "openai-completions",
          baseUrl: server.url.href + "v1",
          apiKey: "fixture",
          models: [{ id: "test", name: "test", contextWindow: 100000, maxTokens: 2048 }],
        },
      },
    }),
  );
  writeFileSync(join(agentDir, "settings.json"), JSON.stringify({ retry: { enabled: false } }));
  const previous = process.env.PI_CODING_AGENT_DIR;
  process.env.PI_CODING_AGENT_DIR = agentDir;
  return async () => {
    if (previous === undefined) delete process.env.PI_CODING_AGENT_DIR;
    else process.env.PI_CODING_AGENT_DIR = previous;
    await server.stop(true);
  };
}
