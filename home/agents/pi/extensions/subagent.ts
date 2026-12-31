// Subagent — delegate work to background Pi sessions with isolated context.
//
// Tools (no slash commands by design):
//   subagent_create   Spawn one or more subagents in parallel; returns ids immediately.
//   subagent_wait     Block until the given subagents finish (or a timeout hits).
//   subagent_result   Read the current/final output of given subagents without blocking.
//   subagent_retry    Start another attempt for a failed or interrupted subagent.
//   subagent_destroy  Cancel running attempts and remove them from the registry.
//
// Viewer: `/subagents` (or ctrl+shift+s) opens an interactive browser to
// inspect each subagent's status, usage, and full message transcript.
//
// Model selection: `model` is optional and inherits the dispatching session's
// model when omitted. A specified model is resolved against the available
// catalogue; unknown or ambiguous names are errors, never a silent fallback.
// The first create call of a session appends the available model list to its
// result so the model can resolve user mentions to full provider/id strings.
//
// Other extensions (cron) dispatch subagents through the event-bus contract in
// `lib/subagent-bus.ts`; each live attempt publishes its terminal state once.

import type {
  ExtensionAPI,
  ExtensionContext,
  ToolRenderers,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { availableModels } from "./lib/model-choice.ts";
import {
  SUBAGENT_FINISHED_CHANNEL,
  SUBAGENT_SERVICE_CHANNEL,
  type SubagentService,
  type SubagentServiceReply,
} from "./lib/subagent-bus.ts";
import {
  createSubagentCoordinator,
  DEFAULT_WAIT_TIMEOUT_MS,
  type DispatchContext,
  type SubagentCoordinator,
  type SubagentObserver,
} from "./lib/subagent-core.ts";
import {
  formatCreateToolResult,
  formatDestroyToolResult,
  formatFinishedNotification,
  formatReportBatchToolResult,
  formatRetryToolResult,
} from "./lib/subagent-format.ts";
import { FileSubagentStore, MemorySubagentStore } from "./lib/subagent-store.ts";
import {
  renderCreateCall,
  renderCreateResult,
  renderDestroyCall,
  renderOutcome,
  renderResultCall,
  renderToolText,
  renderWaitCall,
  showSubagentBrowser,
} from "./lib/subagent-ui.ts";

const MAX_TASKS_PER_CREATE = 8;

function toDispatchContext(ctx: ExtensionContext): DispatchContext {
  return {
    cwd: ctx.cwd,
    availableModels: availableModels(ctx),
    inheritedModel: ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : undefined,
    thinkingLevel: ctx.thinkingLevel,
    isProjectTrusted: () => ctx.isProjectTrusted(),
  };
}

function closedToolResult() {
  return {
    content: [{ type: "text" as const, text: "Subagent session is closed." }],
    details: { isError: true },
  };
}

function createPiHostObserver(
  pi: ExtensionAPI,
  getCtx: () => ExtensionContext | undefined,
): SubagentObserver {
  let displayedRunning: number | undefined;
  return (event) => {
    const ctx = getCtx();
    switch (event.type) {
      case "finished":
        pi.events.emit(SUBAGENT_FINISHED_CHANNEL, event.event);
        if (event.notifyRequested) {
          pi.sendMessage(
            {
              customType: "subagent-finished",
              content: formatFinishedNotification(event.event, event.attempt),
              display: true,
              details: {
                id: event.event.id,
                attempt: event.attempt,
                status: event.event.status,
              },
            },
            { triggerTurn: true, deliverAs: "followUp" },
          );
        }
        break;
      case "usage":
        pi.appendUsage?.(event.entry);
        break;
      case "changed":
        if (!ctx?.hasUI || displayedRunning === event.runningCount) break;
        displayedRunning = event.runningCount;
        ctx.ui.setStatus(
          "subagent",
          event.runningCount > 0
            ? `⚙ ${event.runningCount} subagent${event.runningCount === 1 ? "" : "s"} running · /subagents`
            : undefined,
        );
        break;
      case "storage_error":
        if (ctx?.hasUI) ctx.ui.notify(event.error.message, "error");
        else console.error(event.error.message);
        break;
    }
  };
}

export default function (pi: ExtensionAPI) {
  let coordinator: SubagentCoordinator | undefined;
  let lastCtx: ExtensionContext | undefined;
  let detachHost: (() => void) | undefined;
  let detachBus: (() => void) | undefined;
  let modelListInjected = false;

  // Pi exposes renderer resolution as middleware. Remember the presentation it
  // supplies when a tool is drawn in this session, including extension tools.
  const toolRenderers = new Map<string, ToolRenderers>();
  pi.registerToolRenderer((name, next) => {
    const renderer = next();
    if (renderer) toolRenderers.set(name, renderer);
    return renderer;
  });

  async function teardownSession(): Promise<void> {
    detachBus?.();
    detachBus = undefined;
    detachHost?.();
    detachHost = undefined;
    lastCtx?.ui.setStatus("subagent", undefined);
    lastCtx = undefined;
    const active = coordinator;
    coordinator = undefined;
    if (active) await active.close();
  }

  pi.on("session_start", async (_event, ctx) => {
    await teardownSession();
    lastCtx = ctx;
    modelListInjected = false;
    const sessionFile = ctx.sessionManager.getSessionFile();
    const next = createSubagentCoordinator({
      store: sessionFile ? new FileSubagentStore(sessionFile) : new MemorySubagentStore(),
    });
    coordinator = next;
    detachHost = next.subscribe(createPiHostObserver(pi, () => lastCtx));
    // Other extensions cannot share our module state (each extension is loaded
    // through its own jiti registry), so they request this service over the
    // shared event bus. The reply is synchronous; see `lib/subagent-bus.ts`.
    detachBus = pi.events.on(SUBAGENT_SERVICE_CHANNEL, (data: unknown) => {
      const reply = data as SubagentServiceReply | undefined;
      if (typeof reply !== "function" || !coordinator) return;
      const service: SubagentService = {
        create: (specs, callCtx) => {
          lastCtx = callCtx;
          return coordinator!.create(specs, toDispatchContext(callCtx));
        },
      };
      reply(service);
    });
    next.sync();
  });

  pi.on("session_shutdown", teardownSession);

  pi.on("tool_result", (event) => {
    if (!event.toolName.startsWith("subagent_")) return;
    return (event.details as { isError?: boolean } | undefined)?.isError
      ? { isError: true }
      : undefined;
  });

  const NotifyParam = Type.Optional(
    Type.Boolean({
      description: "Send one follow-up to this session when each requested attempt finishes.",
    }),
  );

  const ModelParam = Type.Optional(
    Type.String({
      description:
        'Full "provider/id" (e.g. "anthropic/claude-sonnet-4-5"). Omit to inherit the current session model. Unknown or ambiguous names are an error — never silently fall back.',
    }),
  );

  const IdsParam = Type.Array(
    Type.String({ description: "Subagent ID returned by subagent_create" }),
    { minItems: 1 },
  );

  pi.registerTool({
    name: "subagent_create",
    label: "Subagent Create",
    description: [
      "Start background subagents with independent in-memory Pi sessions and return their ids immediately.",
      "Pass several tasks to run them in parallel.",
      "Use subagent_wait or subagent_result to follow up. Use subagent_retry to retry a failed or interrupted task.",
    ].join(" "),
    parameters: Type.Object({
      notify: NotifyParam,
      tasks: Type.Array(
        Type.Object({
          task: Type.String({ description: "Self-contained task for the subagent" }),
          model: ModelParam,
          cwd: Type.Optional(
            Type.String({ description: "Working directory; defaults to the session cwd" }),
          ),
        }),
        { description: `Tasks to run in parallel (max ${MAX_TASKS_PER_CREATE})`, minItems: 1 },
      ),
    }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (!coordinator) return closedToolResult();
      if (params.tasks.length > MAX_TASKS_PER_CREATE) {
        return {
          content: [
            {
              type: "text",
              text: `Too many tasks (${params.tasks.length}); max is ${MAX_TASKS_PER_CREATE} per call.`,
            },
          ],
          details: { created: [], isError: true },
        };
      }
      const dispatchCtx = toDispatchContext(ctx);
      const created = coordinator.create(params.tasks, dispatchCtx, { notify: params.notify });
      const models = modelListInjected
        ? undefined
        : ((modelListInjected = true), dispatchCtx.availableModels);
      return formatCreateToolResult(created, { notify: params.notify, availableModels: models });
    },

    renderCall: renderCreateCall,
    renderResult: renderCreateResult,
  });

  pi.registerTool({
    name: "subagent_retry",
    label: "Subagent Retry",
    description:
      "Explicitly start a fresh attempt for a failed, aborted, or interrupted subagent. Keeps the task ID, original prompt, working directory, and launch options. Works after resuming a saved session.",
    parameters: Type.Object({ ids: IdsParam, notify: NotifyParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (!coordinator) return closedToolResult();
      return formatRetryToolResult(
        coordinator.retry(params.ids, toDispatchContext(ctx), { notify: params.notify }),
      );
    },
  });

  pi.registerTool({
    name: "subagent_wait",
    label: "Subagent Wait",
    description:
      "Wait for all requested tasks (default) or set until='any' to return when one finishes. In codemode, 'any' returns reports and pendingIds for the next wait. Timeout returns current progress.",
    parameters: Type.Object({
      ids: IdsParam,
      until: Type.Optional(Type.Union([Type.Literal("any"), Type.Literal("all")])),
      timeout_ms: Type.Optional(
        Type.Number({ description: `Max wait in ms. Default ${DEFAULT_WAIT_TIMEOUT_MS}.` }),
      ),
    }),
    outputSchema: Type.Union([
      Type.String(),
      Type.Object({
        results: Type.Array(
          Type.Object({
            id: Type.String(),
            attempt: Type.Number(),
            status: Type.String(),
            report: Type.String(),
          }),
        ),
        pendingIds: Type.Array(Type.String()),
        unknown: Type.Array(Type.String()),
      }),
    ]),

    async execute(_toolCallId, params, signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (!coordinator) return closedToolResult();
      const until = params.until ?? "all";
      const batch = await coordinator.wait(params.ids, {
        until,
        timeoutMs: params.timeout_ms,
        signal,
      });
      return formatReportBatchToolResult(batch, until);
    },

    renderCall: renderWaitCall,
    renderResult: renderOutcome,
  });

  pi.registerTool({
    name: "subagent_result",
    label: "Subagent Result",
    description:
      "Read the current state and output of the given subagents without blocking. Finished subagents return their final output; running ones return progress only.",
    parameters: Type.Object({ ids: IdsParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (!coordinator) return closedToolResult();
      return formatReportBatchToolResult(coordinator.inspect(params.ids));
    },

    renderCall: renderResultCall,
    renderResult: renderOutcome,
  });

  pi.registerTool({
    name: "subagent_destroy",
    label: "Subagent Destroy",
    description:
      "Cancel the given subagents and remove them from the registry. Ids become invalid afterwards.",
    parameters: Type.Object({ ids: IdsParam }),

    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      lastCtx = ctx;
      if (!coordinator) return closedToolResult();
      return formatDestroyToolResult(coordinator.destroy(params.ids));
    },

    renderCall: renderDestroyCall,
    renderResult: (result, _options, theme) => renderToolText(result, theme),
  });

  const openBrowser = async (ctx: ExtensionContext) => {
    if (!coordinator) return;
    lastCtx = ctx;
    await showSubagentBrowser({
      ctx,
      coordinator,
      getDispatchContext: () => toDispatchContext(ctx),
      settings: pi.getSettings(),
      toolRenderers,
    });
  };

  pi.registerCommand("subagents", {
    description: "Browse subagents and inspect their transcripts",
    handler: async (_args, ctx) => openBrowser(ctx),
  });

  pi.registerShortcut("ctrl+shift+s", {
    description: "Browse subagents",
    handler: openBrowser,
  });
}
