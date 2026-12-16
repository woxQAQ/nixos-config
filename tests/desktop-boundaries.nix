{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  environments = {
    gnome = {
      environment = "gnome";
      noctalia = false;
      hyprland = false;
      niri = false;
      umbriel = false;
      session = false;
    };
    niri = {
      environment = "niri";
      noctalia = true;
      hyprland = false;
      niri = true;
      umbriel = false;
      session = true;
    };
    umbriel = {
      environment = "umbriel";
      noctalia = true;
      hyprland = false;
      niri = false;
      umbriel = true;
      session = true;
    };
    hyprland = {
      environment = "hyprland";
      noctalia = false;
      hyprland = true;
      niri = false;
      umbriel = false;
      session = true;
    };
    none = {
      environment = null;
      noctalia = false;
      hyprland = false;
      niri = false;
      umbriel = false;
      session = false;
    };
  };
  check =
    name: expected:
    let
      host = flake.nixosConfigurations.windows-vm1.extendModules {
        modules = [
          {
            modules.desktop.environment = lib.mkForce expected.environment;
            # The checkout has no wallpaper assets; startup commands are outside this fixture.
            home-manager.users.woxQAQ.wayland.windowManager.hyprland.settings.exec-once =
              lib.mkForce
                [ ];
          }
          (lib.mkIf (expected.environment == "niri") {
            # config.kdl includes ./niri-hardware.kdl, which is host-specific.
            home-manager.users.woxQAQ.xdg.configFile."niri/niri-hardware.kdl".text = "";
          })
          (lib.mkIf (expected.environment == "umbriel") {
            # config.toml includes umbriel-hardware.toml, which is host-specific.
            home-manager.users.woxQAQ.xdg.configFile."umbriel/umbriel-hardware.toml".text =
              "";
          })
        ];
      };
      home = host.config.home-manager.users.woxQAQ;
      packages = map (package: package.pname or package.name) home.home.packages;
      qtPalette = settings: {
        custom = settings.Appearance.custom_palette;
        path = settings.Appearance.color_scheme_path or null;
      };
      expectedPalette = qtct: {
        custom = expected.noctalia;
        path =
          if expected.noctalia then
            "${home.xdg.configHome}/${qtct}/colors/noctalia.conf"
          else
            null;
      };
      actual = {
        noctalia = home.programs.noctalia.enable;
        noctaliaGreeter = host.config.services.displayManager.noctalia-greeter.enable;
        tuigreet =
          host.config.services.greetd.enable
          && host.config.services.greetd.useTextGreeter
          && lib.hasInfix "tuigreet" host.config.services.greetd.settings.default_session.command;
        recordingTool = lib.elem "gpu-screen-recorder" packages;
        hyprshot = lib.elem "hyprshot" packages;
        hyprland = home.wayland.windowManager.hyprland.enable;
        waybar = home.programs.waybar.enable;
        mako = home.services.mako.enable;
        session = home.home.file ? ".wayland-session";
        niriConfig = home.xdg.configFile ? "niri/config.kdl";
        niriPolkit = home.systemd.user.services ? niri-flake-polkit;
        umbrielSystem = host.config.programs.umbriel.enable;
        umbrielConfig = home.xdg.configFile ? "umbriel/config.toml";
        umbrielPolkit = home.systemd.user.services ? umbriel-polkit;
        qt5 = qtPalette home.qt.qt5ctSettings;
        qt6 = qtPalette home.qt.qt6ctSettings;
      };
      wanted = {
        inherit (expected) noctalia hyprland session;
        noctaliaGreeter = expected.noctalia;
        tuigreet = expected.hyprland;
        recordingTool = expected.noctalia;
        hyprshot = expected.hyprland;
        waybar = expected.hyprland;
        mako = expected.hyprland;
        niriConfig = expected.niri;
        niriPolkit = expected.niri;
        umbrielSystem = expected.umbriel;
        umbrielConfig = expected.umbriel;
        umbrielPolkit = expected.umbriel;
        qt5 = expectedPalette "qt5ct";
        qt6 = expectedPalette "qt6ct";
      };
    in
    assert lib.assertMsg (
      actual == wanted
    ) "${name}: expected ${builtins.toJSON wanted}, got ${builtins.toJSON actual}";
    assert home.gtk.enable && home.qt.enable && home.programs.mpv.enable;
    assert home.programs.firefox.enable && lib.elem "wl-clipboard" packages;
    assert
      expected.noctalia
      -> (
        !host.config.services.greetd.useTextGreeter
        && lib.hasInfix "noctalia-greeter-session" host.config.services.greetd.settings.default_session.command
      );
    # Force Home Manager's generated files and assertions for each full configuration.
    assert builtins.isString home.home.activationPackage.drvPath;
    true;
  hyprlandWithNoctalia =
    let
      host = flake.nixosConfigurations.windows-vm1.extendModules {
        modules = [
          {
            modules.desktop.environment = lib.mkForce "hyprland";
            home-manager.users.woxQAQ.programs.noctalia.enable = lib.mkForce true;
            home-manager.users.woxQAQ.wayland.windowManager.hyprland.settings.exec-once =
              lib.mkForce
                [ ];
          }
        ];
      };
    in
    assert host.config.services.displayManager.noctalia-greeter.enable;
    assert !host.config.services.greetd.useTextGreeter;
    assert
      !lib.hasInfix "tuigreet" host.config.services.greetd.settings.default_session.command;
    true;
in
(lib.mapAttrs check environments)
// {
  inherit hyprlandWithNoctalia;
}
