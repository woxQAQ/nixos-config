# computer-use — headless X11 session for agents

This module provides the headless X11 session used by the `cua-vm` libvirt
guest. It is **not** a normal desktop configuration and is not meant to be
used interactively by a person. See `plans/004-computer-use.md` for the
design record.

## Purpose

Give a computer-use agent a virtual 1920x1080 X display it can observe and
control: screenshots, window discovery/activation, synthetic input, and the
AT-SPI accessibility tree. The agent harness stays on the workstation
(`woxQAQ`) and connects over MCP through SSH; this module is only the
"computer" side.

## Input-level control, not CDP

The point of this environment is to look like a real user device, so the
agent drives the browser the way a person would: real X11/AT-SPI input
(`click`, `type_text`, `press_key`, screenshot, accessibility tree). We do
**not** use any CDP-backed browser control:

- attaching to an existing profile needs a launch grant or unrestricted mode,
- it turns on a **persistent, page-detectable** remote-debugging endpoint, and
- it can read data that never renders (cookies, storage) rather than only
  what is on screen.

The browser (`programs.brave`) gets a deliberately minimal flag list. No
`--remote-debugging-port`, no `--enable-automation`, no
`--disable-blink-features=AutomationControlled`: nothing here drives the
browser over CDP, so `navigator.webdriver` is already false. The one flag
with a realism cost is `--force-renderer-accessibility` — few real users
force a11y on — but it is required for the AT-SPI tree the agent reads, so it
stays. `tests/computer-use.nix` fails the build if any forbidden flag is
reintroduced.

## Wiring

- `modules/x86_64-linux/services/computer-use.nix` (system side): linger,
  AT-SPI, dconf, Mesa, fonts, and a `proxyRegion` option that pins the
  timezone to the proxy's exit region. Network leaves through the host's TUN
  proxy, so the guest runs no proxy stack of its own.
- `home/nixos/computer-use.nix` (user side): `xvfb` → `i3` →
  (`x11vnc`, `autocutsel-primary` / `autocutsel-clipboard`) user services,
  the `cua-init` one-shot, the browser flags, and the `cua-mcp-server`
  wrapper.
- `hosts/cua-vm/` + `outputs/cua-vm.nix`: host wiring. The libvirt domain
  XML itself is managed by hand in virt-manager by decision.

## Driver

`computer-use-linux` (agent-sh) is the only driver: an MCP server/CLI with
semantic AT-SPI selectors, compositor-aware window targeting, and single
round-trip post-action verification. It is packaged in
`pkg/computer-use-linux` from the upstream prebuilt release binary.

### Workaround: adding cua-driver later

If browser-semantic operations beyond computer-use-linux's coverage are ever
needed, trycua/cua's `cua-driver` can be added (see
`plans/004-computer-use.md`, "Workaround" section): package the
`cua-driver-rs` prebuilt binary, run `cua-driver telemetry disable` before
`cua-driver serve` (its telemetry is on by default), start the daemon with
**no launch grant**, and expose it over stdio MCP the same way. Never pass
`--grant existing-profile` or unrestricted mode — that re-introduces the CDP
surface this design avoids.

## The i3 config

The generated config is intentionally minimal: a font, `default_border
normal` (title bars keep the client area slightly smaller than the screen,
matching a real desktop), and the one-shot `cua-init` as the only autostart.
There are no keybindings or bars; agents drive the session through the
driver, not the keyboard.

`cua-init` publishes `DISPLAY`/`XDG_SESSION_TYPE` to the systemd user
manager (so MCP servers spawned later inherit them), clears a stale
`WAYLAND_DISPLAY`, and enables the AT-SPI bridge via a gsettings key.

## Access

- **Agents**: the harness on the workstation uses `ssh cua-vm cua-mcp-server`
  as a stdio MCP command. The wrapper pins `DISPLAY` and `XDG_RUNTIME_DIR`
  because a non-interactive SSH shell inherits neither.
- **Manual inspection**: `x11vnc` binds `127.0.0.1:5900` with no password,
  so reach it through an SSH tunnel rather than exposing the port:

  ```bash
  ssh -L 5900:127.0.0.1:5900 cua-vm
  # then point the VNC client at 127.0.0.1:5900
  ```

## Clipboard

Xvfb has no clipboard of its own and an X11 selection lives only as long as
the application that owns it, so without help a VNC client's clipboard sync
is unreliable. Two `autocutsel` instances mirror the `PRIMARY` and
`CLIPBOARD` selections, which makes copy/paste work both inside the session
and between it and the VNC client.
