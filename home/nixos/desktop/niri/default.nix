{
  pkgs,
  lib,
  osConfig,
  config,
  desktopCommands,
  ...
}@args:
let
  cfg = osConfig.modules.desktop;
  enabled = cfg.environment == "niri";
in
{
  config = lib.mkIf enabled (
    lib.mkMerge [
      (import ./conf args)
      {
        xdg.configFile."niri/session-keys.kdl".text = with desktopCommands; ''
          binds {
              ${lib.optionalString (terminal != null)
                ''Mod+Return hotkey-overlay-title="Open a Terminal" { spawn "${terminal}"; }''
              }
              Mod+Space hotkey-overlay-title="Open launcher" { spawn-sh "${launcher}"; }
              Ctrl+Alt+L { spawn-sh "${lock}"; }
              XF86MonBrightnessUp allow-when-locked=true { spawn-sh "${brighter}"; }
              XF86MonBrightnessDown allow-when-locked=true { spawn-sh "${dimmer}"; }
          }
        '';
      }
      {
        assertions = [
          {
            assertion = config.xdg.configFile ? "niri/niri-hardware.kdl";
            message = ''
              Niri config.kdl includes ./niri-hardware.kdl, so hosts enabling modules.desktop.environment = "niri" must define xdg.configFile."niri/niri-hardware.kdl".
            '';
          }
        ];
        home.packages = with pkgs; [
          xwayland-satellite
        ];
        systemd.user.services.niri-flake-polkit = {
          Unit = {
            Description = "PolicyKit Authentication Agent provided by niri-flake";
            After = [
              "graphical-session.target"
            ];
            Wants = [ "graphical-session-pre.target" ];
          };
          Install.WantedBy = [ "niri.service" ];
          Service = {
            Type = "simple";
            ExecStart = "${pkgs.kdePackages.polkit-kde-agent-1}/libexec/polkit-kde-authentication-agent-1";
            Restart = "on-failure";
            RestartSec = 1;
            TimeoutStopSec = 10;
          };
        };
        home.file.".wayland-session" = {
          source =
            pkgs.writeScript "init-session" # sh
              ''
                # trying to stop a previous niri session
                systemctl --user is-active niri.service && systemctl --user stop niri.service
                # and then we start a new one
                /run/current-system/sw/bin/niri-session
              '';
          executable = true;
        };
      }
    ]
  );
}
