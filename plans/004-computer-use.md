# Plan 004：cua-vm — headless computer-use 虚拟桌面

> 执行者：逐步执行并验证，每 Phase 结束跑一次验证命令并记录结果。除本文声明的文件外不改动机器既有行为；触发 STOP 条件时报告，不自行扩大范围。完成后更新 `plans/README.md`。
>
> 漂移检查：`git diff --stat 38c9f64..HEAD -- pkg/computer-use-linux modules/x86_64-linux/services/computer-use.nix home/nixos/computer-use.nix hosts/cua-vm outputs/cua-vm.nix tests/computer-use.nix`。同时检查工作区未提交修改。

## Status

- Priority：P2
- Effort：L（guest 安装与人工验证占大头）
- Risk：MED，新增 VM 与新用户服务；不触碰 woxQAQ 现有服务的运行行为
- Depends on：none
- Category：feature
- Planned at：commit `38c9f64`，2026-11-24

## 决策记录（维护者 2026-11-24 已确认）

1. 主机命名 `cua-vm`（对齐 `windows-vm1` 惯例后去序号）。
2. Agent harness 留在 woxQAQ（pi 为主力）；VM 只承担 "computer 侧"，harness 通过 MCP over stdio 经 SSH 连入。不为 VM 复制 agent 栈、规则、skills 与 agenix identity。
3. libvirt guest 定义**不纳入 Nix 管理**：用 virt-manager 手动创建 guest，仓库只管理 guest 内的 NixOS 配置。
4. 只接 computer-use-linux 一个驱动；cua-driver 不引入。接入 cua-driver 的方法作为 workaround 记录在本文末尾，需要时再按它实施。

## Why this matters

给 agent 一台"像真电脑"的 X11 桌面：截图、AT-SPI accessibility tree、合成输入（click/type/key）。与个人工作站隔离，浏览器以真实用户形态运行。设计参照 ryan4yin/nix-config 的 headless i3 computer-use 环境，立场一致：**输入层控制，不用 CDP**——不加 `--remote-debugging-port`、不加 `--enable-automation`、不给 cua-driver launch grant（本设计直接不引入 cua-driver），因此 `navigator.webdriver` 天然为 false，页面无法通过自动化特征检测。

接入拓扑与 ryan 的差异：他的 agent harness 跑在 VM 里（VM 兼作 agent 工作机）；我们的 harness 固定在 woxQAQ，MCP 走 `ssh cua-vm cua-mcp-server`（stdio over SSH）。桌面操作场景下延迟无感，且 secrets/dotfiles 无需在 VM 复制一份。

```mermaid
flowchart TB
    subgraph host["woxQAQ (workstation)"]
        PI["pi harness"]
        MCPJSON["~/.pi/agent/mcp.json<br/>(Home Manager 生成)"]
        PI --- MCPJSON
    end
    subgraph guest["cua-vm (libvirt guest, 手动创建)"]
        XVFB["xvfb.service (:0, 1920x1080x24)"] --> I3["i3.service (极简配置)"]
        I3 --> INIT["cua-init (一次性)<br/>广播 DISPLAY 给 systemd user manager<br/>开 toolkit-accessibility"]
        CUL["computer-use-linux MCP server"]
        BRAVE["Brave/Chromium (无 CDP flags)"]
        VNC["x11vnc 127.0.0.1:5900"]
        AC["autocutsel x2 (PRIMARY/CLIPBOARD)"]
    end
    MCPJSON -->|"ssh cua-vm cua-mcp-server<br/>(stdio MCP)"| CUL
    CUL --> ATSPI["AT-SPI tree / X11 input / screenshots"]
    PI -.->|"ssh -L 5900 手动查看"| VNC
```

## 现状事实（已审计）

- `hosts/woxQAQ/vm.nix` 已启用 `virtualisation.libvirtd`（qemu_kvm + swtpm）与 virt-manager；加 guest 无需新系统配置。
- `modules/x86_64-linux/services/` 是"注册制"服务模块目录（default.nix 只 imports，各模块默认关闭），本计划的新系统模块放这里。
- `modules/x86_64-linux/desktop/fonts.nix` 提供完整字体集；VM 需要同样的字体（稀疏字体是指纹信号），但 VM 不应导入整个 desktop 模块（它含 greetd/niri 等会话组件）。
- `outputs/windows-vm1.nix` 是现有最简 guest 输出样板：`mylib.mkHost` + home-modules（nixos 基础 + workstation profile）。
- `home/agents/` 目前不管理 pi 的 `mcp.json`（pi 读 `~/.pi/agent/mcp.json`）；本计划首次以 Home Manager `home.file` 生成它。
- 驱动上游：`agent-sh/computer-use-linux`，发布预编译二进制（glibc，gnu target），最新 release v0.7.66，提供 `computer-use-linux-{x86_64,aarch64}-unknown-linux-gnu` 及配套 `.sha256`。上游暂无 nix 打包，需自建 `pkg/computer-use-linux`。
- woxQAQ 的 flclash 为 TUN 模式，guest NAT 流量天然经代理出去；VM 内不装代理栈，DNS 走 libvirt 默认（host 解析）。时区用 `proxyRegion` 选项与出口区域保持一致。

## Phase 1：打包 computer-use-linux

### 1.1 `pkg/computer-use-linux/default.nix`

参照 `pkg/delta-bin/default.nix` 的预编译二进制打包模式：

- `stdenvNoCC.mkDerivation`，`fetchurl` 拉 `computer-use-linux-{target}`（target 由 `stdenv.hostPlatform.system` 映射：`x86_64-linux → x86_64-unknown-linux-gnu`，`aarch64-linux → aarch64-unknown-linux-gnu`）。
- hash 用上游同名 `.sha256` 文件转 SRI（v0.7.66：x86_64 `1cae9839…` → `sha256-HK6YOawwIQ4w36Cej9V5iGHWEl9uIjVwE76G3qP60cw=`；aarch64 `35fb9006…` → `sha256-NfuQBit8WJa5xvRlAuCMcjZj0qcVcBmdXLXM7jEYOEU=`）。
- 二进制为静态 Rust（gnu target），依赖 `stdenv.cc.cc.lib`；如 autoPatchelf 报缺库再补。装到 `$out/bin/computer-use-linux`。
- `meta.mainProgram = "computer-use-linux"`。
- 版本升级方式：手改 version + 两个 hash（上游 release 附 `.sha256` 文件），不建 updateScript（升级频率低）。

### 1.2 接入 overlay

`overlays/default.nix` 的 `modifications` 增加一行：`computer-use-linux = prev.callPackage ../pkg/computer-use-linux { };`（按字母序插入）。

### 1.3 验证

```bash
nix build .#pkgs.x86_64-linux.computer-use-linux --no-link
nix run .#pkgs.x86_64-linux.computer-use-linux -- --help
```

STOP 条件：预编译二进制在本仓库锁定的 nixpkgs 上 patchelf 后无法运行（glibc 符号缺失等）→ 报告，转用 `cargo install` 源码打包方案前先请示。

## Phase 2：system 模块 `modules/x86_64-linux/services/computer-use.nix`

选项命名空间用 `modules.services.computerUse`（对齐 `modules.services.mac-camera`）：

- `enable = mkEnableOption "headless computer-use environment (X11 + desktop automation)"`。
- `proxyRegion = mkOption (enum ["us" "jp"], default "us")`：决定 `time.timeZone`（us → America/Los_Angeles，jp → Asia/Tokyo），保持时区与出口 IP 区域一致，消除"中国时区 + 美国出口"这类自动化信号。
- config（`mkIf cfg.enable`）：
  - `users.users.${username}.linger = true`；
  - `services.gnome.at-spi2-core.enable = true`；
  - `programs.dconf.enable = true`；
  - `hardware.graphics.enable = true`（Mesa 软件渲染）；
  - 字体：系统级 `fonts.packages` 引入与 `modules/x86_64-linux/desktop/fonts.nix` 相同的集合（提取共享：把字体列表提为 `modules/x86_64-linux/desktop/fonts.nix` 内的一个 let 表达式或独立 option `modules.desktop.fontPackages`，VM 侧引用；不改变 woxQAQ 现有字体行为）。
  - 注册进 `modules/x86_64-linux/services/default.nix` 的 imports。

验证：`just check-hosts` 求值通过（此模块尚未被任何 host 启用，属回归检查）。

## Phase 3：home 模块 `home/nixos/computer-use.nix`

选项 `modules.computerUse = { enable, vnc }`（默认关）：

- `home.packages`：`i3 kitty xdotool xclip autocutsel xvfb glib gsettings-desktop-schemas computer-use-linux` + `lib.optional cfg.vnc x11vnc`。
- systemd user services（全部 `Restart = "always"; RestartSec = 2; WantedBy = ["default.target"]`）：
  - `xvfb`：`Xvfb :0 -screen 0 1920x1080x24 -nolisten tcp`；
  - `i3`（After/Requires xvfb，Environment 注入 `DISPLAY=:0 XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=i3`）；
  - `autocutsel-primary` / `autocutsel-clipboard`（After/Wants xvfb）；
  - `x11vnc`（`mkIf cfg.vnc`）：`-display :0 -localhost -nopw -forever -shared -rfbport 5900`。
- `xdg.configFile."i3/config".text`：仅 `font pango:monospace 10`、`default_border normal`、`exec --no-startup-id <initScript>`。
- init script（`pkgs.writeShellScript "cua-init"`）：
  1. `dbus-update-activation-environment --systemd DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP`（让后续 SSH spawn 的 MCP 进程经 user manager 拿到 DISPLAY）；
  2. `systemctl --user unset-environment WAYLAND_DISPLAY`；
  3. `gsettings set org.gnome.desktop.interface toolkit-accessibility true`（GSETTINGS_BACKEND=dconf，失败容忍）。
- `cua-mcp-server` wrapper（`pkgs.writeShellScriptBin`）：`export DISPLAY=:0 XDG_RUNTIME_DIR=/run/user/$(id -u)` 后 `exec computer-use-linux mcp "$@"`。SSH 非交互 shell 不带 X 环境，host 侧 mcp.json 因此只需一行 `ssh cua-vm cua-mcp-server`。

验证：`just check-hosts`。

## Phase 4：主机与接线

### 4.1 `hosts/cua-vm/`

- `hardware-configuration.nix`：guest 装好后由 `nixos-generate-config` 生成（virt-manager 默认 virtio 磁盘/网卡 → `virtio_scsi`/`virtio_blk`、`virtio_net`）。
- `default.nix`：
  - `modules.services.computerUse.enable = true`；
  - networking：hostName `cua-vm`，用 libvirt 默认 DHCP（`networking.useDHCP = true` 或接口级）；
  - `services.openssh.enable = true`；authorizedKeys 与 `modules/x86_64-linux/system/users.nix` 同一集合（三把公钥原样复制）；
  - `system.stateVersion` 取安装时 nixpkgs 版本；
  - `users.users.woxQAQ` 常规创建（`modules/public` 已含 users 模块时确认 username 注入即可）。

### 4.2 `outputs/cua-vm.nix`

对齐 `outputs/windows-vm1.nix`：

```nix
nixos-modules = [
  ../hosts/cua-vm
  ../modules/x86_64-linux/packages
  ../modules/x86_64-linux/system
  ../modules/x86_64-linux/services
  ../modules/public
];
home-modules = [
  ../home/nixos
  ../home/public/profiles/developer.nix
  ../home/nixos/computer-use.nix
  { modules.computerUse.enable = true; modules.computerUse.vnc = true; }
];
```

注意：**不导入** `modules/x86_64-linux/desktop`（含 greetd/会话组件）；`environment = null` 不适用（该 option 默认 "hyprland"，desktop 模块未导入即无效果）。

### 4.3 guest 创建（手动，virt-manager）

记录步骤即可，不入库：

1. virt-manager 新建 VM `cua-vm`：4 vCPU / 8G RAM / 40G qcow2（virtio），NAT 网络，无显示设备依赖（Xvfb 软渲染，不需要 GPU 直通）。
2. NixOS minimal ISO 启动 → 分区（EFI + ext4 或直接复用 disko 模式，执行者按 windows-vm1 先例选最简路径）→ `nixos-install --flake /path/to/nixos-config#cua-vm`（配置先经 git 同步或 `nix copy` 进 ISO 环境）。
3. host 侧 `~/.ssh/config` 增加 `Host cua-vm` 条目（`home/public/ssh.nix` 加静态块，IP 用 libvirt 默认网段 192.168.122.x， guest 装好后回填）。

### 4.4 pi 接入 `home/agents/mcp.nix`

- 新文件生成 `home.file.".pi/agent/mcp.json".text = builtins.toJSON { mcpServers.cua = { command = "ssh"; args = [ "cua-vm" "cua-mcp-server" ]; description = "..."; }; }`；
- 在 `home/agents/default.nix` imports 中加入；该文件只在 woxQAQ 生效（agents 模块当前仅 workstation host 导入，cua-vm 自身走 developer profile，不冲突；若求值发现 cua-vm 也拿到此文件，用 `lib.optionalAttrs` 按 hostname 门控）。
- **授权边界**：此 mcp.json 让 pi 会话拥有对 VM 桌面的完整输入控制。这属于"每 harness 手工配置 MCP"惯例的首次 Nix 化，改动本身低风险；工具暴露面由 pi 的 `/mcp` 管理，不在 Nix 层细化。

验证：woxQAQ `switch` 后 `pi mcp list` 显示 cua connected；在 pi 会话中让 agent 于 VM 内启动浏览器、点击、截图各一次。

## Phase 5：测试与文档

### 5.1 `tests/computer-use.nix`

参照 `tests/desktop-boundaries.nix` 的 `builtins.getFlake` 求值模式，断言：

- `nixosConfigurations.cua-vm` 可求值，`config.modules.services.computerUse.enable == true`；
- home-manager 激活 derivation 中 xvfb/i3 user service 存在且 `Restart = "always"`；
- browser（若 VM 装浏览器，见 5.2）`commandLineArgs` 不含 `remote-debugging-port`、`enable-automation`、`disable-blink-features`；
- x11vnc ExecStart 含 `-localhost`。

### 5.2 浏览器

VM 安装 Brave（`programs.brave.enable` + `commandLineArgs = browserFlags`）。browserFlags 刻意最小：`--force-webrtc-ip-handling-policy=disable_non_proxied_udp`（出口经 host 代理，非代理 UDP 必须禁）、`--force-renderer-accessibility`（AT-SPI 树必需，唯一 realism cost）、`--lang=en-US --window-size=1920,1080 --no-first-run --no-default-browser-check`。放进 `home/nixos/computer-use.nix`，与 user services 同文件。

### 5.3 模块 README

`home/nixos/computer-use/README.md`（或同级）说明设计理由，至少覆盖：输入层而非 CDP 的立场、为什么不给 remote-debugging-port、时区/代理一致性、手动 VNC 走 SSH tunnel、以及"cua-driver 接入见 plans/004 workaround 节"。

### 5.4 收尾验证

```bash
just check        # pre-commit 全量
just check-hosts  # 六主机 + cua-vm 求值
```

更新 `plans/README.md` 表格：`004 | cua-vm computer-use 虚拟桌面 | P2 | L | 无 | DONE`，附执行记录。

## Workaround：未来接入 cua-driver（暂不实施）

需要 cua-driver（trycua/cua，浏览器语义操作更强）时：

1. `pkg/cua-driver/default.nix`：fetchurl 拉 `trycua/cua` release `cua-driver-rs-v<ver>-linux-x86_64-binary.tar.gz`（参考 ryan4yin/nur-packages `pkgs/cua-driver`：autoPatchelfHook + `xorg.libX11 libXi libxkbcommon`），产物 `bin/cua-driver` + `lib/cua-driver/`（含 node runtime `.node`）。
2. home 模块加 user service：`ExecStartPre = cua-driver telemetry disable`（其 telemetry 默认开，必须在 daemon 前关）、`ExecStart = cua-driver serve`——**不带任何 launch grant**；权限模式在 daemon 启动时固定，运行中不可被 agent 提升。
3. MCP 侧同样走 stdio：host mcp.json 的 command 改为 `ssh cua-vm cua-driver-mcp`（wrapper exec `cua-driver mcp`）。
4. 红线（与反 CDP 立场同源）：永不传 `--grant existing-profile` 或 unrestricted 模式——那会打开持久、页面可检测的 CDP 调试端点，并能读到不渲染的数据（cookies/storage）。

## 不做 / 明确排除

- 不把 libvirt domain XML 纳入 Nix（维护者决策）。
- 不在 VM 装 agent harness、规则、skills、secrets（维护者决策）。
- 不动 woxQAQ 的 flclash、niri、桌面配置；fonts 提取只允许"新增共享引用"，不允许改变现有主机的求值结果。
- 不引入 cua-driver（Phase 1–5 范围外）。
