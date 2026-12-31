// Interactive TUI browser, full-screen transcript overlay, and Pi tool
// renderers for subagents. All `@earendil-works/pi-tui` dependencies live here.

import type {
  AgentToolResult,
  ExtensionAPI,
  ExtensionContext,
  KeybindingsManager,
  Theme,
  ToolRenderers,
} from "@earendil-works/pi-coding-agent";
import {
  matchesKey,
  Text,
  truncateToWidth,
  wrapTextWithAnsi,
  type TUI,
  type TuiMouseEvent,
} from "@earendil-works/pi-tui";
import type {
  DispatchContext,
  SubagentCoordinator,
  SubagentSnapshot,
  SubagentStatus,
} from "./subagent-core.ts";
import { formatBrowserLine, formatElapsed, formatUsage, statusIcon } from "./subagent-format.ts";
import { SubagentTranscript } from "./subagent-transcript.ts";

// ---------------------------------------------------------------------------
// Pi tool renderers
// ---------------------------------------------------------------------------

export function renderToolText(result: AgentToolResult<unknown>, theme: Theme): Text {
  const text = result.content.find((part) => part.type === "text");
  return new Text(theme.fg("toolOutput", text?.text ?? "(no output)"), 0, 0);
}

export function renderOutcome(
  result: AgentToolResult<unknown>,
  { expanded }: { expanded: boolean },
  theme: Theme,
): Text {
  const details = result.details as
    | { results: { status: SubagentStatus }[]; unknown: string[] }
    | undefined;
  if (expanded || !details) return renderToolText(result, theme);
  const counts = new Map<SubagentStatus, number>();
  for (const { status } of details.results) counts.set(status, (counts.get(status) ?? 0) + 1);
  const labels = [...counts].map(([status, count]) => `${statusIcon(status)} ${count} ${status}`);
  if (details.unknown.length) labels.push(theme.fg("error", `${details.unknown.length} unknown`));
  return new Text(labels.join(" · ") || theme.fg("muted", "(nothing to report)"), 0, 0);
}

export function renderCreateCall(
  args: { tasks?: { task: string; model?: string }[] },
  theme: Theme,
  { expanded }: { expanded: boolean },
): Text {
  let text =
    theme.fg("toolTitle", theme.bold("subagent_create ")) +
    theme.fg("accent", `${args.tasks?.length ?? 0} task(s)`);
  if (expanded) {
    for (const task of args.tasks ?? []) {
      const model = task.model ? ` [${task.model}]` : "";
      text += `\n  ${theme.fg("dim", `${task.task}${model}`)}`;
    }
  }
  return new Text(text, 0, 0);
}

export function renderCreateResult(
  result: AgentToolResult<unknown>,
  { expanded }: { expanded: boolean },
  theme: Theme,
): Text {
  const details = result.details as { created: { id: string }[]; failures?: string[] } | undefined;
  if (expanded || !details?.failures) return renderToolText(result, theme);
  const parts: string[] = [];
  if (details.created.length) {
    parts.push(theme.fg("success", details.created.map(({ id }) => id).join(", ")));
  }
  if (details.failures.length) {
    parts.push(theme.fg("error", `${details.failures.length} failed to start`));
  }
  return new Text(parts.join(" · ") || theme.fg("muted", "(nothing created)"), 0, 0);
}

export function renderWaitCall(args: { ids?: string[]; timeout_ms?: number }, theme: Theme): Text {
  const timeout = args.timeout_ms ? ` ${Math.round(args.timeout_ms / 1000)}s` : "";
  return new Text(
    theme.fg("toolTitle", theme.bold("subagent_wait ")) +
      theme.fg("accent", (args.ids ?? []).join(", ")) +
      theme.fg("muted", timeout),
    0,
    0,
  );
}

export function renderResultCall(args: { ids?: string[] }, theme: Theme): Text {
  return new Text(
    theme.fg("toolTitle", theme.bold("subagent_result ")) +
      theme.fg("accent", (args.ids ?? []).join(", ")),
    0,
    0,
  );
}

export function renderDestroyCall(args: { ids?: string[] }, theme: Theme): Text {
  return new Text(
    theme.fg("toolTitle", theme.bold("subagent_destroy ")) +
      theme.fg("warning", (args.ids ?? []).join(", ")),
    0,
    0,
  );
}

// ---------------------------------------------------------------------------
// Interactive browser & full-screen transcript overlay
// ---------------------------------------------------------------------------

class SubagentBrowser {
  private selectedId?: string;
  private error?: string;

  constructor(
    private coordinator: SubagentCoordinator,
    private getDispatchContext: () => DispatchContext,
    private tui: TUI,
    private theme: Theme,
    private openDetail: (snapshot: SubagentSnapshot) => void,
    private done: () => void,
  ) {}

  invalidate(): void {}

  private selectedIndex(snapshots: SubagentSnapshot[]): number {
    return Math.max(
      0,
      snapshots.findIndex((s) => s.id === this.selectedId),
    );
  }

  handleInput(data: string): void {
    if (matchesKey(data, "escape") || data === "q") {
      this.done();
      return;
    }
    const snapshots = this.coordinator.list();
    if (snapshots.length === 0) return;
    const selected = this.selectedIndex(snapshots);
    const snapshot = snapshots[selected];
    const { id } = snapshot;
    this.selectedId = id;
    this.error = undefined;

    if (matchesKey(data, "up") || data === "k") {
      this.selectedId = snapshots[(selected - 1 + snapshots.length) % snapshots.length].id;
    } else if (matchesKey(data, "down") || data === "j") {
      this.selectedId = snapshots[(selected + 1) % snapshots.length].id;
    } else if (matchesKey(data, "return") || matchesKey(data, "enter")) {
      this.openDetail(snapshot);
      return;
    } else if (data === "r") {
      const outcome = this.coordinator.retry([id], this.getDispatchContext());
      this.error = outcome.failures[0];
    } else if (data === "d") {
      const outcome = this.coordinator.destroy([id]);
      this.error = outcome.failures[0];
      if (!this.error) {
        this.selectedId = (snapshots[selected + 1] ?? snapshots[selected - 1])?.id;
      }
    } else {
      return;
    }
    this.tui.requestRender();
  }

  render(width: number): string[] {
    const th = this.theme;
    const snapshots = this.coordinator.list();
    const lines: string[] = [
      th.fg("accent", th.bold("Subagents")) + th.fg("dim", `  ${snapshots.length} total`),
    ];
    if (snapshots.length === 0) {
      lines.push(th.fg("muted", "  (none yet)"));
    }
    const selected = this.selectedIndex(snapshots);
    const page = Math.max(1, this.tui.terminal.rows - 6);
    const start = Math.max(0, Math.min(selected - Math.floor(page / 2), snapshots.length - page));
    for (const [index, snapshot] of snapshots.slice(start, start + page).entries()) {
      const cursor = start + index === selected ? th.fg("accent", "▸ ") : "  ";
      lines.push(cursor + formatBrowserLine(snapshot));
    }
    if (this.error) lines.push(th.fg("error", this.error.split("\n")[0]));
    const retry = snapshots[selected]?.canRetry ? " · r retry" : "";
    lines.push("", th.fg("dim", `↑/↓ move · enter details${retry} · d destroy · esc close`));
    return lines.map((l) => truncateToWidth(l, width));
  }
}

class SubagentDetail {
  private scroll = 0;
  private follow = true;
  private page = 1;
  private width = 0;
  private bodyTop = 0;
  private lines: readonly string[] = [];
  private blockStarts: number[] = [];
  private loadedKey?: string;
  private transcriptError?: string;

  constructor(
    private snapshot: SubagentSnapshot,
    private coordinator: SubagentCoordinator,
    private tui: TUI,
    private theme: Theme,
    private keys: KeybindingsManager,
    private transcript: SubagentTranscript,
    private done: () => void,
  ) {}

  invalidate(): void {
    this.transcript.invalidate();
  }

  private scrollBy(delta: number): void {
    const end = Math.max(0, this.lines.length - this.page);
    this.scroll = Math.max(0, Math.min(end, this.scroll + delta));
    this.follow = delta > 0 && this.scroll === end;
  }

  handleMouse(event: TuiMouseEvent) {
    if (event.type === "wheel" && event.wheelDelta) {
      this.scrollBy(event.wheelDelta);
      return { handled: true };
    }
    const row = event.y - this.bodyTop;
    if (row < 0 || row >= this.page || event.x < 1 || event.x > this.width) return;
    return this.transcript.handleMouse({
      ...event,
      x: event.x - 1,
      y: this.scroll + row,
      width: this.width,
      height: this.lines.length,
    });
  }

  handleInput(data: string): void {
    if (matchesKey(data, "escape") || matchesKey(data, "backspace") || data === "q") {
      this.done();
      return;
    }
    if (data === "v") {
      this.transcript.toggleTools();
      this.transcript.setThinkingHidden(!this.transcript.expanded);
    } else if (this.keys.matches(data, "app.tools.expand")) {
      this.transcript.toggleTools();
    } else if (this.keys.matches(data, "app.thinking.toggle")) {
      this.transcript.setThinkingHidden();
    } else if (matchesKey(data, "end") || data === "G") {
      this.follow = true;
    } else if (matchesKey(data, "home") || data === "g") {
      this.scroll = 0;
      this.follow = false;
    } else if (matchesKey(data, "up") || data === "k") {
      this.scrollBy(-1);
    } else if (matchesKey(data, "pageUp") || data === "b") {
      this.scrollBy(-this.page);
    } else if (matchesKey(data, "down") || data === "j") {
      this.scrollBy(1);
    } else if (matchesKey(data, "pageDown") || data === " ") {
      this.scrollBy(this.page);
    } else {
      return;
    }
    this.tui.requestRender();
  }

  render(width: number): string[] {
    const th = this.theme;
    const rows = Math.max(1, this.tui.terminal.rows);
    const inner = Math.max(1, width - 2);
    const latest = this.coordinator.get(this.snapshot.id);
    if (latest && latest.attempt === this.snapshot.attempt) {
      this.snapshot = latest;
    }
    const h = this.snapshot;

    if (h.isLocal) {
      this.transcript.sync(this.coordinator.readMessages(h.id, h.attempt));
    } else {
      const key = `${h.attempt}:${h.status}:${h.finishedAt ?? ""}`;
      if (this.loadedKey !== key) {
        this.loadedKey = key;
        try {
          this.transcript.sync(this.coordinator.readMessages(h.id, h.attempt));
          this.transcriptError = undefined;
        } catch (error) {
          this.transcriptError = error instanceof Error ? error.message : String(error);
        }
      }
    }

    const lines = this.transcript.render(inner);
    if (lines !== this.lines || this.width !== inner) {
      const anchor = this.blockStarts.findLastIndex((start) => start <= this.scroll);
      const offset = this.scroll - (this.blockStarts[anchor] ?? 0);
      let start = 0;
      this.blockStarts = this.transcript.children.map((block) => {
        const top = start;
        start += block.render(inner).length;
        return top;
      });
      if (anchor >= 0) {
        const next = this.blockStarts[anchor + 1] ?? lines.length;
        this.scroll = Math.max(
          this.blockStarts[anchor],
          Math.min(next - 1, this.blockStarts[anchor] + offset),
        );
      }
      this.lines = lines;
      this.width = inner;
    }

    const duration = h.status === "interrupted" ? undefined : formatElapsed(h.elapsedSeconds);
    const stats = [duration, formatUsage(h.usage)].filter(Boolean).join(" · ");
    const header = [
      th.fg("accent", th.bold(h.id)) + `  attempt #${h.attempt} · ${h.status} · ${h.model}`,
      ...(stats ? [th.fg("muted", stats)] : []),
      th.fg("muted", h.task.replace(/\s+/g, " ").trim()),
      th.fg("border", "─".repeat(inner)),
    ];
    const error = this.transcriptError ?? h.error;
    if (error) header.splice(1, 0, th.fg("error", error.split("\n")[0]));
    const help = `esc back · v ${this.transcript.expanded ? "collapse" : "expand"} · ↑↓ scroll · space/b page · g/G top/end`;
    const helpLines = wrapTextWithAnsi(help, inner);
    // On short terminals reserve a body row before optional metadata and hints.
    const hints = rows >= 5 ? helpLines.slice(0, Math.min(helpLines.length, rows - 4)) : [];
    header.length = Math.min(header.length, Math.max(0, rows - hints.length - 2));
    this.bodyTop = header.length;
    this.page = Math.max(1, rows - header.length - hints.length - 1);
    const end = Math.max(0, this.lines.length - this.page);
    this.scroll = this.follow ? end : Math.min(this.scroll, end);
    const body = this.lines.slice(this.scroll, this.scroll + this.page);
    if (!body.length) body.push(th.fg("muted", "(no messages yet)"));
    while (body.length < this.page) body.push("");
    const position = this.lines.length
      ? `${this.scroll + 1}–${Math.min(this.scroll + this.page, this.lines.length)}/${this.lines.length}`
      : "0 lines";
    const footer = th.fg(
      "muted",
      position + (h.status === "running" && this.follow ? " · following" : ""),
    );
    return [...header, ...body, footer, ...hints.map((line) => th.fg("muted", line))]
      .slice(0, rows)
      .map((line) => truncateToWidth(" " + truncateToWidth(line, inner), width));
  }
}

export interface SubagentBrowserDeps {
  readonly ctx: ExtensionContext;
  readonly coordinator: SubagentCoordinator;
  readonly getDispatchContext: () => DispatchContext;
  readonly settings: ReturnType<ExtensionAPI["getSettings"]>;
  readonly toolRenderers: ReadonlyMap<string, ToolRenderers>;
}

function attachLiveRedraw(
  coordinator: SubagentCoordinator,
  tui: TUI,
  isRunning: () => boolean,
): () => void {
  let timer: ReturnType<typeof setInterval> | undefined;
  const syncTimer = (running: boolean) => {
    if (running && timer === undefined) {
      timer = setInterval(() => tui.requestRender(), 1000);
      timer.unref?.();
    } else if (!running && timer !== undefined) {
      clearInterval(timer);
      timer = undefined;
    }
  };
  syncTimer(isRunning());
  const unsubscribe = coordinator.subscribe((event) => {
    if (event.type === "changed") {
      syncTimer(isRunning());
      tui.requestRender();
    } else if (event.type === "finished") {
      syncTimer(isRunning());
      tui.requestRender();
    }
  });
  return () => {
    unsubscribe();
    if (timer !== undefined) {
      clearInterval(timer);
      timer = undefined;
    }
  };
}

function openDetailView(deps: SubagentBrowserDeps, snapshot: SubagentSnapshot): void {
  let detach: (() => void) | undefined;
  const settled = deps.ctx.ui.custom<undefined>(
    (tui, theme, keys, done) => {
      const transcript = new SubagentTranscript(
        tui,
        snapshot.cwd,
        deps.settings,
        deps.toolRenderers,
        deps.ctx.ui.getToolsExpanded(),
      );
      const detail = new SubagentDetail(
        snapshot,
        deps.coordinator,
        tui,
        theme,
        keys,
        transcript,
        () => done(undefined),
      );
      detach = attachLiveRedraw(
        deps.coordinator,
        tui,
        () => deps.coordinator.get(snapshot.id)?.status === "running",
      );
      return detail;
    },
    {
      overlay: true,
      overlayOptions: {
        anchor: "center",
        width: "100%",
        maxHeight: "100%",
      },
    },
  );
  const cleanup = () => detach?.();
  void settled.then(cleanup, cleanup);
}

export async function showSubagentBrowser(deps: SubagentBrowserDeps): Promise<void> {
  if (deps.ctx.mode !== "tui") return;
  deps.coordinator.sync();
  let detach: (() => void) | undefined;
  try {
    await deps.ctx.ui.custom<undefined>((tui, theme, _keybindings, done) => {
      const browser = new SubagentBrowser(
        deps.coordinator,
        deps.getDispatchContext,
        tui,
        theme,
        (snapshot) => openDetailView(deps, snapshot),
        () => done(undefined),
      );
      detach = attachLiveRedraw(deps.coordinator, tui, () =>
        deps.coordinator.list().some((s) => s.status === "running"),
      );
      return browser;
    });
  } finally {
    detach?.();
  }
}
