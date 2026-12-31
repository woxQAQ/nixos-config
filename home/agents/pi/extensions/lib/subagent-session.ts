import {
  type AgentSessionEvent,
  createAgentSessionRuntime,
  createAgentSessionServices,
  createAgentSessionFromServices,
  createCodemodeExtension,
  createMcpExtension,
  createToolSearchExtension,
  getAgentDir,
  hasTrustRequiringProjectResources,
  ProjectTrustStore,
  SessionManager,
  SettingsManager,
} from "@earendil-works/pi-coding-agent";
import type { SubagentAttempt } from "./subagent-store.ts";

/** Tools that require interactive TUI mode or should not recurse inside a subagent. */
const BLOCKED_SUBAGENT_TOOLS = new Set(["lazygit", "tuicr"]);

function isSubagentAllowedTool(name: string): boolean {
  return (
    !BLOCKED_SUBAGENT_TOOLS.has(name) && !name.startsWith("subagent_") && !name.startsWith("cron_")
  );
}

/** Minimal parent session facts needed to inherit project trust for the child cwd. */
export interface SubagentParentContext {
  readonly cwd: string;
  readonly isProjectTrusted: () => boolean;
}

/** Execution seam satisfied by `runSubagentSession` in production and scripted runners in tests. */
export type SubagentRunner = (
  record: Readonly<SubagentAttempt>,
  parent: SubagentParentContext,
  signal: AbortSignal,
  onEvent: (event: AgentSessionEvent) => void,
) => Promise<void>;

/** One isolated conversation, with tools and project resources rooted at the attempt's cwd. */
export async function runSubagentSession(
  record: Readonly<SubagentAttempt>,
  parent: SubagentParentContext,
  signal: AbortSignal,
  onEvent: (event: AgentSessionEvent) => void,
): Promise<void> {
  const { cwd } = record;
  const agentDir = getAgentDir();
  const settingsManager = SettingsManager.create(cwd, agentDir, { projectTrusted: false });
  const trusted =
    cwd === parent.cwd
      ? parent.isProjectTrusted()
      : (new ProjectTrustStore(agentDir).get(cwd) ??
        (!hasTrustRequiringProjectResources(cwd) ||
          settingsManager.getDefaultProjectTrust() === "always"));
  settingsManager.setProjectTrusted(trusted);
  const runtime = await createAgentSessionRuntime(
    async ({ sessionManager }) => {
      const services = await createAgentSessionServices({
        cwd,
        agentDir,
        settingsManager,
        modelRuntimeSignal: signal,
        resourceLoaderOptions: {
          extensionFactories: [
            {
              name: "codemode",
              factory: createCodemodeExtension(),
              builtin: true,
              replaceable: true,
            },
            {
              name: "tool-search",
              factory: createToolSearchExtension(),
              builtin: true,
              replaceable: true,
            },
            { name: "mcp", factory: createMcpExtension(), builtin: true, replaceable: true },
          ],
        },
      });
      try {
        signal.throwIfAborted();
        const name = record.modelArg;
        const slash = name?.indexOf("/") ?? -1;
        const model =
          name && slash > 0
            ? services.modelRuntime.getModel(name.slice(0, slash), name.slice(slash + 1))
            : undefined;
        if (name && !model) throw new Error(`Model ${name} is unavailable in ${cwd}`);
        const child = await createAgentSessionFromServices({
          services,
          sessionManager,
          model,
          thinkingLevel: record.thinking,
        });
        return { ...child, services, diagnostics: services.diagnostics };
      } catch (error) {
        services.resourceLoader.getExtensions().runtime.invalidate?.();
        await services.modelRuntime.settleCredentialWrites();
        throw error;
      }
    },
    { cwd, agentDir, sessionManager: SessionManager.inMemory(cwd) },
  );

  const { session } = runtime;
  const abort = () => {
    void session.abort();
  };
  const unsubscribe = session.subscribe(onEvent);
  signal.addEventListener("abort", abort, { once: true });
  try {
    signal.throwIfAborted();
    await session.bindExtensions({ mode: "print", shutdownHandler: abort });
    signal.throwIfAborted();
    const activeTools = session.getActiveToolNames();
    const filteredTools = activeTools.filter(isSubagentAllowedTool);
    if (filteredTools.length !== activeTools.length) {
      session.setActiveToolsByName(filteredTools);
    }
    let handled = false;
    await session.prompt(`Task: ${record.task}`, {
      expandPromptTemplates: false,
      source: "extension",
      preflightResult(disposition) {
        handled = disposition === "handled";
        // Cancellation may have arrived during an asynchronous input hook.
        if (signal.aborted && disposition === "started") queueMicrotask(abort);
      },
    });
    if (handled)
      throw new Error("An extension handled the subagent prompt before it reached the model");
  } finally {
    signal.removeEventListener("abort", abort);
    unsubscribe();
    await runtime.dispose();
  }
}
