# Global Agents Configuration

use llm-agents flake to apply agent.

## Support Agents

- pi
- codex(cli)
- kimi code
- grok
- amp

- t3code
- maka
- bb(cli / desktop)

## Layout

- `catalog.nix`: internal registry of agent names, harness dotfile targets, and upstream skill path helpers
- `options.nix`: host-level options (`modules.agents.{cli, desktop, extraPackages, artideck}`)
- `default.nix`: common base (`pi`, shared toolchain, generated global instructions) plus host-selected CLI/desktop agents
- `artideck/`: installs `pkgs.artideck`, pairs the unpacked browser extension into `${xdg.dataHome}/artideck/extension` (auto-loaded in Chromium; load unpacked once in Google Chrome), and mounts hook-only native Artideck integrations (without upstream workflow skills or `route` bootstrap) only for agents enabled on each host
- `skills.nix`: mounts the skills packaged in `pkg/agent-skills` (plus `obelisk-cli`, `tuicr`, and local repo skills including `artideck` when enabled) into each harness's skills directory

## Pi 终端工具

在 Pi 中使用 `/review [revisions] [directory]` 打开 tuicr，使用
`/lazygit [directory]` 打开 lazygit；省略目录时使用当前会话的工作目录。
两者也分别注册了 `tuicr`、`lazygit` 工具供 agent 调用。打开时暂停 Pi 界面，退出后恢复会话。
`/lazygit` 的目录参数按完整路径读取，包含空格时无需加引号；相对路径基于会话目录。
需要本机已安装对应程序；lazygit 使用现有 Home Manager Git 配置。

本地扩展按条目从 `home/agents/pi/extensions/` 建立可写链接到
`~/.pi/agent/extensions/`，修改已有扩展后在 Pi 中执行 `/reload` 即可生效，新增
扩展文件需要重新 switch。

## Skills

The skill sources are pinned upstream repos packaged by `pkg/agent-skills`, not
vendored files in this tree. Bumping a source means changing its `rev`/`hash`
there. The package installs all skills under each source's skill root (including
nested categories), using the `name` in `SKILL.md` frontmatter as the directory
name. Templates outside these roots are excluded.

Skills are stored at `share/skills/agent-skills/<source>/<name>` so different
sources can publish the same name without overwriting one another.

Choose which skills agents can use in `enabledSkills` in `home/agents/skills.nix`.
Its keys identify sources and its values list enabled skill names, for example:

```nix
mattpocock = [ "research" "teach" ];
pstack = [ "unslop" ];
```

Only selected skills are linked into every supported agent directory. Selected
names must be unique across sources because agent directories have a flat layout.
Keep delegated skills enabled together (for example, `grill-me` and `grilling`).
The obelisk skill ships inside `pkgs.obelisk-cli` together with the CLI it
documents; `skills.nix` links it from the CLI package instead of `agent-skills`.
Local repo-maintained skills live under `home/agents/skills/<name>/` and are
linked into `selectedSkills` directly in `home/agents/skills.nix`.
