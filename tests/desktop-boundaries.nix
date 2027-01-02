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
      host = flake.nixosConfigurations.woxQAQ.extendModules {
        modules = [
          {
            modules.desktop.environment = lib.mkForce expected.environment;
            # The checkout has no wallpaper assets; startup commands are outside this fixture.
            home-manager.users.woxQAQ.wayland.windowManager.hyprland.settings.exec-once =
              lib.mkForce
                [ ];
          }
        ];
      };
      home = host.config.home-manager.users.woxQAQ;
      packages = map (package: package.pname or package.name) home.home.packages;
      systemPackages = map (
        package: package.pname or package.name
      ) host.config.environment.systemPackages;
      extraPortals = map (
        package: package.pname or package.name
      ) host.config.xdg.portal.extraPortals;
      useLuciole = expected.umbriel && expected.noctalia;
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
        noctaliaService = home.systemd.user.services ? noctalia;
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
        luciole =
          host.config.programs.luciole.enable && lib.elem "luciole" systemPackages;
        luciolePortal =
          lib.elem "luciole" extraPortals
          &&
            (host.config.xdg.portal.config.umbriel."org.freedesktop.impl.portal.FileChooser"
              or null
            ) == "luciole;gtk";
        nautilus = lib.elem "nautilus" systemPackages;
        qt5 = qtPalette home.qt.qt5ctSettings;
        qt6 = qtPalette home.qt.qt6ctSettings;
        tuicrTheme = home.modules.agents.tuicr.theme;
      };
      wanted = {
        inherit (expected) noctalia hyprland session;
        noctaliaService = expected.noctalia;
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
        luciole = useLuciole;
        luciolePortal = useLuciole;
        nautilus = !useLuciole;
        qt5 = expectedPalette "qt5ct";
        qt6 = expectedPalette "qt6ct";
        tuicrTheme =
          if expected.noctalia then
            "noctalia"
          else
            "catppuccin-${home.catppuccin.flavor}";
      };
    in
    assert lib.assertMsg (
      actual == wanted
    ) "${name}: expected ${builtins.toJSON wanted}, got ${builtins.toJSON actual}";
    assert home.gtk.enable && home.qt.enable && home.programs.mpv.enable;
    assert
      expected.niri
      -> lib.hasInfix "/bin/ghostty" home.xdg.configFile."niri/session-keys.kdl".text;
    assert
      expected.umbriel
      ->
        lib.hasInfix "/bin/ghostty"
          home.xdg.configFile."umbriel/session-keys.toml".text;
    assert
      expected.hyprland
      -> (
        lib.any (lib.hasInfix "/bin/ghostty") home.wayland.windowManager.hyprland.settings.bind
        &&
          lib.hasInfix "/bin/ghostty"
            home.programs.anyrun.extraConfigFiles."applications.ron".text
      );
    assert home.programs.firefox.enable && lib.elem "wl-clipboard" packages;
    assert
      expected.noctalia
      -> (
        !host.config.services.greetd.useTextGreeter
        && lib.hasInfix "noctalia-greeter-session" host.config.services.greetd.settings.default_session.command
        &&
          home.programs.noctalia.settings.theme.templates.user.tuicr.output_path
          == "$XDG_CONFIG_HOME/tuicr/themes/noctalia.toml"
        && home.programs.noctalia.settings.theme.templates.user.tuicr.input_path_modes
          ? dark
        && home.programs.noctalia.settings.theme.templates.user.tuicr.input_path_modes
          ? light
        &&
          home.programs.noctalia.settings.theme.templates.user.tuicr-syntax.output_path
          == "$XDG_CONFIG_HOME/tuicr/themes/noctalia.tmTheme"
      );
    # Force Home Manager's generated files and assertions for each full configuration.
    assert builtins.isString home.home.activationPackage.drvPath;
    true;
  templateOwnership =
    let
      withTemplates =
        ids:
        (flake.nixosConfigurations.woxQAQ.extendModules {
          modules = [
            {
              home-manager.users.woxQAQ.modules.noctalia.templateIds = lib.mkForce ids;
            }
          ];
        }).config.home-manager.users.woxQAQ;
      terminal = withTemplates [
        "ghostty"
        "glow"
        "lazygit"
        "unknown"
      ];
      editors = withTemplates [
        "helix"
        "zed"
        "yazi"
      ];
    in
    assert terminal.programs.ghostty.settings.theme == [ "noctalia" ];
    assert
      !terminal.catppuccin.nushell.enable && !terminal.catppuccin.glamour.enable;
    assert !terminal.catppuccin.lazygit.enable;
    assert
      terminal.home.sessionVariables.LG_CONFIG_FILE
      == "${terminal.xdg.configHome}/lazygit/config.yml";
    assert editors.catppuccin.lazygit.enable;
    assert terminal.catppuccin.helix.enable && terminal.catppuccin.yazi.enable;
    assert !terminal.qt.qt5ctSettings.Appearance.custom_palette;
    assert editors.catppuccin.ghostty.enable && editors.catppuccin.nushell.enable;
    assert editors.catppuccin.glamour.enable && !editors.catppuccin.yazi.enable;
    assert !editors.catppuccin.helix.enable;
    assert editors.programs.helix.settings.theme == "noctalia-local";
    assert
      editors.programs.noctalia.settings.theme.templates.user.helix-local.output_path
      == "$XDG_CONFIG_HOME/helix/themes/noctalia-local.toml";
    assert
      !(terminal.programs.noctalia.settings.theme.templates.user ? helix-local);
    assert editors.programs.zed-editor.userSettings.theme.light == "Noctalia Light";
    assert editors.programs.yazi.theme.flavor.dark == "noctalia";
    true;
  hyprlandWithNoctalia =
    let
      host = flake.nixosConfigurations.woxQAQ.extendModules {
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
    assert !host.config.programs.luciole.enable;
    assert lib.elem "nautilus" (
      map (
        package: package.pname or package.name
      ) host.config.environment.systemPackages
    );
    true;
  umbrielWithoutNoctalia =
    let
      defaults =
        (builtins.fromTOML (
          builtins.readFile ../home/nixos/desktop/umbriel/conf/keybind.toml
        )).keybinds;
      host = flake.nixosConfigurations.woxQAQ.extendModules {
        modules = [
          {
            modules.desktop.environment = lib.mkForce "umbriel";
            home-manager.users.woxQAQ.programs.noctalia.enable = lib.mkForce false;
            home-manager.users.woxQAQ.modules.public.terminal.emulators = lib.mkForce [ ];
          }
        ];
      };
      systemPackages = map (
        package: package.pname or package.name
      ) host.config.environment.systemPackages;
    in
    assert host.config.security.pam.services ? swaylock;
    assert
      let
        generated =
          host.config.home-manager.users.woxQAQ.xdg.configFile."umbriel/session-keys.toml".text;
        keys =
          defaults
          // (builtins.fromTOML (builtins.unsafeDiscardStringContext generated)).keybinds;
        actions = builtins.toJSON keys;
      in
      lib.hasInfix "/bin/swaylock" keys."Ctrl+Alt+L".action
      && lib.hasInfix "/bin/fuzzel" keys."Mod+Space".action
      && !(lib.hasInfix "noctalia" actions || lib.hasInfix "ghostty" actions);
    assert !host.config.programs.luciole.enable;
    assert !(lib.elem "luciole" systemPackages);
    assert lib.elem "nautilus" systemPackages;
    true;
in
(lib.mapAttrs check environments)
// {
  inherit hyprlandWithNoctalia templateOwnership umbrielWithoutNoctalia;
}
