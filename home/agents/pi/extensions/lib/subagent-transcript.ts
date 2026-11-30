import type { Message } from "@earendil-works/pi-ai";
import {
  AssistantMessageComponent,
  createBashToolDefinition,
  createEditToolDefinition,
  createFindToolDefinition,
  createGrepToolDefinition,
  createLsToolDefinition,
  createPowerShellToolDefinition,
  createReadToolDefinition,
  createWriteToolDefinition,
  defineTool,
  getMarkdownTheme,
  ToolExecutionComponent,
  type ToolRenderers,
  UserMessageComponent,
  type ExtensionAPI,
} from "@earendil-works/pi-coding-agent";
import { Container, type TUI } from "@earendil-works/pi-tui";

const builtins = new Map<string, (cwd: string) => ToolRenderers>([
  ["bash", (cwd) => defineTool(createBashToolDefinition(cwd))],
  ["edit", (cwd) => defineTool(createEditToolDefinition(cwd))],
  ["find", (cwd) => defineTool(createFindToolDefinition(cwd))],
  ["grep", (cwd) => defineTool(createGrepToolDefinition(cwd))],
  ["ls", (cwd) => defineTool(createLsToolDefinition(cwd))],
  ["powershell", (cwd) => defineTool(createPowerShellToolDefinition(cwd))],
  ["read", (cwd) => defineTool(createReadToolDefinition(cwd))],
  ["write", (cwd) => defineTool(createWriteToolDefinition(cwd))],
]);

/** Replay completed messages into the same components used by Pi's chat transcript. */
export class SubagentTranscript extends Container {
  private consumed = 0;
  private pending = new Map<string, ToolExecutionComponent>();
  private hideThinking: boolean;

  constructor(
    private tui: TUI,
    private cwd: string,
    private settings: ReturnType<ExtensionAPI["getSettings"]>,
    private renderers: ReadonlyMap<string, ToolRenderers>,
    public expanded: boolean,
  ) {
    super();
    this.hideThinking = settings.hideThinkingBlock ?? false;
  }

  toggleTools(): void {
    this.expanded = !this.expanded;
    for (const block of this.children) {
      if (block instanceof ToolExecutionComponent) block.setExpanded(this.expanded);
    }
  }

  setThinkingHidden(hidden = !this.hideThinking): void {
    this.hideThinking = hidden;
    for (const block of this.children) {
      if (block instanceof AssistantMessageComponent) block.setHideThinkingBlock(hidden);
    }
  }

  private addTool(name: string, id: string, args: unknown): ToolExecutionComponent {
    const renderer = this.renderers.get(name) ?? builtins.get(name)?.(this.cwd) ?? {};
    const tool = new ToolExecutionComponent(
      name,
      id,
      args,
      { ...this.settings.terminal, outputPad: this.settings.outputPad },
      renderer,
      this.tui,
      this.cwd,
    );
    if (this.expanded) tool.setExpanded(true);
    this.addChild(tool);
    return tool;
  }

  sync(messages: readonly Message[]): void {
    for (; this.consumed < messages.length; this.consumed++) {
      const msg = messages[this.consumed];
      if (msg.role === "toolResult") {
        const tool =
          this.pending.get(msg.toolCallId) ?? this.addTool(msg.toolName, msg.toolCallId, {});
        tool.updateResult(msg);
        this.pending.delete(msg.toolCallId);
        continue;
      }
      const markdown = {
        ...getMarkdownTheme(),
        codeBlockIndent: this.settings.markdown?.codeBlockIndent ?? "  ",
      };
      if (msg.role === "user") {
        const text =
          typeof msg.content === "string"
            ? msg.content
            : msg.content.map((part) => (part.type === "text" ? part.text : "[image]")).join("\n");
        this.addChild(new UserMessageComponent(text, markdown, this.settings.outputPad));
      } else if (msg.role === "assistant") {
        this.addChild(
          new AssistantMessageComponent(
            msg,
            this.hideThinking,
            markdown,
            undefined,
            this.settings.outputPad,
          ),
        );
        for (const part of msg.content) {
          if (part.type !== "toolCall") continue;
          const tool = this.addTool(part.name, part.id, part.arguments);
          if (msg.stopReason === "aborted" || msg.stopReason === "error") {
            tool.updateResult({
              content: [{ type: "text", text: msg.errorMessage || msg.stopReason }],
              isError: true,
            });
          } else this.pending.set(part.id, tool);
        }
      }
    }
  }
}
