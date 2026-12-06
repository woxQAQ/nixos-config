# User side of the headless computer-use environment: a virtual X11 session
# (Xvfb + i3) that computer-use agents observe and control over MCP. The
# system side (linger, AT-SPI, dconf, fonts, Mesa, timezone) lives in
# modules/x86_64-linux/services/computer-use.nix. See README.md in this
# directory for the design rationale.
{
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.modules.computerUse;

  display = ":0";
  screen = "1920x1080x24";

  # Keep this list minimal: the goal is to look like a real user device, not
  # to harden the browser. Traffic leaves through the host's TUN proxy, so
  # non-proxied WebRTC UDP must stay disabled (a real IP leak would
  # contradict the exit region); everything else is stock-looking.
  #
  # Deliberately absent: every automation/CDP switch. No
  # `--remote-debugging-port` (a persistent, page-detectable endpoint) and no
  # `--enable-automation` / `--disable-blink-features=AutomationControlled`.
  # Nothing here drives the browser over CDP, so `navigator.webdriver` is
  # already false without a flag that only marks the setup as automated.
  browserFlags = [
    "--force-webrtc-ip-handling-policy=disable_non_proxied_udp"
    # Required for the AT-SPI accessibility tree the driver reads; the driver
    # only walks the tree, it cannot make Chromium build one. This is the one
    # flag with a realism cost (few real users force a11y on) and stays only
    # because dropping it risks an empty tree.
    "--force-renderer-accessibility"
    "--lang=en-US"
    "--window-size=1920,1080"
    "--window-position=0,0"
    "--no-first-run"
    "--no-default-browser-check"
  ];

  gsettingsSchemaDir = "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}";

  # Block xvfb.service transition to active until the X server actually accepts
  # connections, avoiding first-boot race crashes in i3/autocutsel/x11vnc.
  waitForX = pkgs.writeShellScript "cua-wait-x" ''
    set -eu
    for _ in $(seq 1 50); do
      if ${pkgs.xdpyinfo}/bin/xdpyinfo -display ${display} >/dev/null 2>&1; then
        exit 0
      fi
      sleep 0.1
    done
    echo "cua-wait-x: Xvfb on ${display} did not become ready in time" >&2
    exit 1
  '';

  # Exec'd by i3 once the X session is up.
  initScript = pkgs.writeShellScript "cua-init" ''
    set -eu

    export DISPLAY=${display}
    export NO_AT_BRIDGE=0
    export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=''${XDG_RUNTIME_DIR}/bus}"

    # Make the X session visible to the systemd/dbus user manager, so MCP
    # servers and other user services started later inherit DISPLAY.
    ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd \
      DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP NO_AT_BRIDGE || true

    # This is an X11 session: drop any stale Wayland variables (left over
    # from a previous session), otherwise tools such as x11vnc refuse to
    # start.
    ${pkgs.systemd}/bin/systemctl --user unset-environment WAYLAND_DISPLAY || true

    # Enable the AT-SPI bridge so computer-use agents can read accessibility
    # trees. at-spi-bus-launcher derives org.a11y.Status.IsEnabled from this
    # key. Pass XDG_DATA_DIRS explicitly so gsettings locates the schema inside
    # a minimal systemd user environment.
    if ! GSETTINGS_BACKEND=dconf \
      XDG_DATA_DIRS="${gsettingsSchemaDir}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}" \
      ${pkgs.glib.bin}/bin/gsettings set org.gnome.desktop.interface toolkit-accessibility true; then
      echo "cua-init: failed to enable toolkit-accessibility via gsettings" >&2
    fi
  '';

  # Entry point for host-side harnesses over `ssh cua-vm cua-mcp-server`.
  # A non-interactive SSH shell inherits neither DISPLAY nor the systemd user
  # session bus, so the wrapper pins them before exec'ing the driver's MCP mode.
  cuaMcpServer = pkgs.writeShellScriptBin "cua-mcp-server" ''
    export DISPLAY=${display}
    export XDG_SESSION_TYPE=x11
    export XDG_CURRENT_DESKTOP=i3
    export NO_AT_BRIDGE=0
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
    export DBUS_SESSION_BUS_ADDRESS="unix:path=''${XDG_RUNTIME_DIR}/bus"
    export XDG_DATA_DIRS="${gsettingsSchemaDir}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
    exec ${pkgs.computer-use-linux}/bin/computer-use-linux mcp "$@"
  '';
in
{
  options.modules.computerUse = {
    enable = lib.mkEnableOption "headless X11/i3 session for computer use";
    vnc = lib.mkEnableOption "a localhost-only x11vnc server for manual access";
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      with pkgs;
      [
        glib # gsettings, to enable the AT-SPI bridge
        gsettings-desktop-schemas # the toolkit-accessibility schema
        i3
        kitty # terminal (supports X11 and Wayland)
        xdotool # XTEST input (fallback / manual use)
        xclip # clipboard
        autocutsel # keep the X PRIMARY and CLIPBOARD selections in sync
        xvfb # headless X server
        computer-use-linux # MCP server / CLI that drives the desktop
        cuaMcpServer
        # brave comes from programs.brave below (its HM module owns the package)
      ]
      ++ lib.optional cfg.vnc pkgs.x11vnc;

    # Headless X server.
    systemd.user.services.xvfb = {
      Unit.Description = "Xvfb headless X server";
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.xvfb}/bin/Xvfb ${display} -screen 0 ${screen} -nolisten tcp";
        ExecStartPost = "${waitForX}";
        Restart = "always";
        RestartSec = 2;
      };
    };

    # Window manager.
    systemd.user.services.i3 = {
      Unit = {
        Description = "i3 window manager (headless X)";
        After = [ "xvfb.service" ];
        Requires = [ "xvfb.service" ];
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        Environment = [
          "DISPLAY=${display}"
          "NO_AT_BRIDGE=0"
          "XDG_SESSION_TYPE=x11"
          "XDG_CURRENT_DESKTOP=i3"
        ];
        ExecStart = "${pkgs.i3}/bin/i3";
        Restart = "always";
        RestartSec = 2;
      };
    };

    # Xvfb has no clipboard of its own, and an X11 selection lives only as
    # long as the app that owns it. Mirror PRIMARY and CLIPBOARD with two
    # autocutsel instances so a VNC client's clipboard (which syncs a single
    # selection) stays usable in both directions.
    systemd.user.services.autocutsel-primary = {
      Unit = {
        Description = "autocutsel (PRIMARY)";
        After = [ "xvfb.service" ];
        Wants = [ "xvfb.service" ];
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        Environment = [ "DISPLAY=${display}" ];
        ExecStart = "${pkgs.autocutsel}/bin/autocutsel -selection PRIMARY";
        Restart = "always";
        RestartSec = 2;
      };
    };

    systemd.user.services.autocutsel-clipboard = {
      Unit = {
        Description = "autocutsel (CLIPBOARD)";
        After = [ "xvfb.service" ];
        Wants = [ "xvfb.service" ];
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        Environment = [ "DISPLAY=${display}" ];
        ExecStart = "${pkgs.autocutsel}/bin/autocutsel -selection CLIPBOARD";
        Restart = "always";
        RestartSec = 2;
      };
    };

    # Manual access only: localhost binding, connect through an SSH tunnel
    # (`ssh -L 5900:127.0.0.1:5900 cua-vm`), so the port is never exposed and
    # no VNC password is needed.
    systemd.user.services.x11vnc = lib.mkIf cfg.vnc {
      Unit = {
        Description = "x11vnc (localhost) for manual access";
        After = [
          "xvfb.service"
          "i3.service"
        ];
        Wants = [ "xvfb.service" ];
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.x11vnc}/bin/x11vnc -display ${display} -localhost -nopw -forever -shared -rfbport 5900";
        Restart = "always";
        RestartSec = 2;
      };
    };

    xdg.configFile."i3/config".text = ''
      # i3 configuration for the headless computer-use session. Keep it
      # minimal; see README.md for the rationale.

      font pango:monospace 10
      default_border normal

      exec --no-startup-id ${initScript}
    '';

    programs.brave = {
      enable = true;
      commandLineArgs = browserFlags;
    };
  };
}
