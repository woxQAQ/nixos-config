{
  pkgs,
  config,
  desktopCommands,
  lib,
  osConfig,
  hostValues ? { },
  ...
}@args:
let
  cfg = osConfig.modules.desktop;
  defaultWallpaper = lib.attrByPath [
    "defaultWallpaper"
  ] "wallhaven-6ldd9x.png" hostValues;
  enabled = cfg.environment == "hyprland";
in
{
  config = lib.mkIf enabled (
    lib.mkMerge [
      (import ./waybar.nix)
      (import ./anyrun.nix args)
      (import ./xdg.nix args)
      (import ./pkgs.nix args)
      (import ./conf args)
      {
        home.file.".wayland-session" = {
          source = "${pkgs.hyprland}/bin/Hyprland";
          executable = true;
        };
        wayland.windowManager.hyprland = {
          enable = true;
          systemd = {
            enable = true;
            variables = [ "--all" ];
          };
          package = pkgs.hyprland;
          settings = {
            bind = lib.optionals (desktopCommands.terminal != null) [
              "SUPER, Return, exec, ${desktopCommands.terminal}"
              "SUPER SHIFT, Return, exec, [fullscreen] ${desktopCommands.terminal}"
            ];
            exec-once =
              let
                wallpaper = pkgs.callPackage ./scripts/wallpaper.nix {
                  inherit defaultWallpaper;
                };
              in
              [
                "${lib.getExe wallpaper}"
                "${lib.getExe' pkgs.clash-nyanpasu "clash-nyanpasu"}"
              ];
            source =
              let
                configPath = "${config.home.homeDirectory}/.config/hypr/configs";
              in
              [
                "${configPath}/fcitx5.conf"
                "${configPath}/exec.conf"
                "${configPath}/keybinds.conf"
                "${configPath}/settings.conf"
                "${configPath}/windowrules.conf"
              ];
            env = [
              # keep-sorted start
              "ELECTRON_OZONE_PLATFORM_HINT,auto"
              "GDK_BACKEND,wayland,x11,*"
              "HYPRCURSOR_SIZE,28"
              "HYPRCURSOR_THEME,Bibata-Modern-Ice"
              "MOZ_ENABLE_WAYLAND,1"
              "MOZ_WEBRENDER,1"
              "NIXOS_OZONE_WL,1"
              "QT_AUTO_SCREEN_SCALE_FACTOR,1"
              "QT_QPA_PLATFORM,wayland;xcb"
              "QT_QPA_PLATFORMTHEME,qt6ct"
              "QT_WAYLAND_DISABLE_WINDOWDECORATION,1"
              "SDL_VIDEODRIVER,wayland"
              "XCURSOR_SIZE,28"
              "XCURSOR_THEME,Bibata-Modern-Ice"
              "XDG_CURRENT_DESKTOP,Hyprland"
              "XDG_SESSION_TYPE,wayland"
              "_JAVA_AWT_WM_NONREPARENTING,1"
              # keep-sorted end
            ];
          };
        };
      }
    ]
  );
}
