{
  username,
  config,
  lib,
  noctalia-greeter,
  pkgs,
  ...
}:
let
  _env = config.modules.desktop.environment;
  iswayland = _env == "hyprland" || _env == "niri" || _env == "umbriel";
  useNoctalia = lib.attrByPath [
    "home-manager"
    "users"
    username
    "programs"
    "noctalia"
    "enable"
  ] (_env == "niri" || _env == "umbriel") config;
in
{
  imports = [
    noctalia-greeter.nixosModules.default
  ];

  config = lib.mkIf iswayland (
    lib.mkMerge [
      {
        security.pam.services = {
          greetd.enableGnomeKeyring = true;
          passwd.enableGnomeKeyring = true;
        };
        programs = {
          seahorse.enable = true;
          gnupg.agent.pinentryPackage = pkgs.pinentry-qt;
        };
        services = {
          xserver.enable = false;
          greetd = {
            enable = true;
            settings.terminal.vt = 1;
          };
        };
      }
      (lib.mkIf useNoctalia {
        services.displayManager.noctalia-greeter = {
          enable = true;
          passwordless-sync-users = [ username ];
          settings = {
            session.default = _env;
            user.default = username;
            cursor = {
              theme = "Bibata-Modern-Ice";
              size = 28;
              path = "${pkgs.bibata-cursors}/share/icons";
            };
          };
        };
      })
      (lib.mkIf (!useNoctalia) {
        # Niri and Umbriel fall back to swaylock when the shell is disabled.
        security.pam.services.swaylock = lib.mkIf (lib.elem _env [
          "niri"
          "umbriel"
        ]) { };
        services.greetd = {
          useTextGreeter = true;
          settings.default_session = {
            user = username;
            command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd $HOME/.wayland-session"; # start wayland session with a TUI login manager
          };
        };
      })
    ]
  );
}
