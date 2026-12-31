{
  pkgs,
  lib,
  osConfig,
  config,
  desktopCommands,
  mylib,
  dotfilesDir,
  umbriel,
  ...
}:
let
  cfg = osConfig.modules.desktop;
  enabled = cfg.environment == "umbriel";
  region = pkgs.writeShellScript "screenshot-region" ''
    selection="$(${lib.getExe pkgs.slurp})" || exit 0
    exec ${lib.getExe pkgs.grim} -g "$selection"
  '';
  mkMutable = mylib.mkMutable dotfilesDir config;
in
{
  imports = [
    umbriel.homeModules.default
  ];
  config = lib.mkIf enabled {
    assertions = [
      {
        assertion = config.xdg.configFile ? "umbriel/umbriel-hardware.toml";
        message = ''
          Umbriel config.toml includes umbriel-hardware.toml, so hosts enabling modules.desktop.environment = "umbriel" must define xdg.configFile."umbriel/umbriel-hardware.toml".
        '';
      }
    ];
    programs.umbriel = {
      enable = true;
      # NixOS installs and registers the session package at the system level.
      package = null;
    };
    xdg.configFile = {
      # The optional include overrides the mutable defaults after activation.
      # With no terminal, shadow the old Ghostty binding with a no-op.
      "umbriel/session-keys.toml".text =
        with desktopCommands;
        ''
          [keybinds]
          "Mod+Return" = { action = "${
            if terminal == null then
              "spawn ${pkgs.coreutils}/bin/true"
            else
              "spawn ${terminal}"
          }", repeat = false }
        ''
        + lib.optionalString (!noctalia) ''
          "Mod" = "spawn ${launcher}"
          "Mod+Space" = { action = "spawn ${launcher}", repeat = false }
          "Ctrl+Alt+L" = { action = "spawn ${lock}", repeat = false }
          "XF86MonBrightnessUp" = { action = "spawn ${brighter}", allow_when_locked = true }
          "XF86MonBrightnessDown" = { action = "spawn ${dimmer}", allow_when_locked = true }
          "XF86AudioRaiseVolume" = { action = "spawn wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1+ -l 1.0", allow_when_locked = true }
          "XF86AudioLowerVolume" = { action = "spawn wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1-", allow_when_locked = true }
          "XF86AudioMute" = { action = "spawn wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle", allow_when_locked = true, repeat = false }
          "XF86AudioPlay" = { action = "spawn playerctl play-pause", allow_when_locked = true, repeat = false }
          "XF86AudioPrev" = { action = "spawn playerctl previous", allow_when_locked = true }
          "XF86AudioNext" = { action = "spawn playerctl next", allow_when_locked = true }
          "Alt+Tab" = "window-focus-next"
          "Alt+Shift+Tab" = "window-focus-previous"
          "Print" = { action = "spawn ${region}", repeat = false }
          "Mod+P" = { action = "spawn ${region}", repeat = false }
          "Alt+Print" = { action = "spawn ${region}", repeat = false }
          "Mod+Ctrl+P" = { action = "spawn ${region}", repeat = false }
          "Ctrl+Print" = { action = "spawn ${lib.getExe pkgs.grim}", repeat = false }
        '';
      "umbriel/config.toml".source = mkMutable ./conf/config.toml;
      "umbriel/keybind.toml".source = mkMutable ./conf/keybind.toml;
      "umbriel/windowrules.toml".source = mkMutable ./conf/windowrules.toml;
      "umbriel/effects".source =
        "${osConfig.programs.umbriel.package}/share/umbriel/effects";
    };
    systemd.user.services.umbriel-polkit = {
      Unit = {
        Description = "PolicyKit Authentication Agent for Umbriel";
        After = [
          "graphical-session.target"
        ];
        Wants = [ "graphical-session-pre.target" ];
      };
      Install.WantedBy = [ "umbriel.service" ];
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
        pkgs.writeScript "init-umbriel-session" # sh
          ''
            systemctl --user is-active umbriel.service && systemctl --user stop umbriel.service
            /run/current-system/sw/bin/start-umbriel
          '';
      executable = true;
    };
  };
}
