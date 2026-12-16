{
  pkgs,
  lib,
  osConfig,
  config,
  mylib,
  dotfilesDir,
  umbriel,
  ...
}:
let
  cfg = osConfig.modules.desktop;
  enabled = cfg.environment == "umbriel";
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
