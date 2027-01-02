{
  config,
  lib,
  noctalia,
  options,
  osConfig,
  pkgs,
  ...
}:
let
  hasTemplate = id: lib.elem id config.modules.noctalia.templateIds;
  hasTuicr = options.modules ? agents && options.modules.agents ? tuicr;
  ghosttyTheme = hasTemplate "ghostty" && config.programs.ghostty.enable;
  helixTheme = hasTemplate "helix" && config.programs.helix.enable;
  # Map Catppuccin module names to the corresponding application IDs.
  templateFor = {
    glamour = "glow";
    nvim = "neovim";
    qt5ct = "qt";
  };
  themedByNoctalia =
    name:
    hasTemplate (templateFor.${name} or name)
    # Nushell's truecolor theme bypasses Ghostty's ANSI palette.
    || (name == "nushell" && ghosttyTheme);
  themeModules = lib.filterAttrs (
    _: opts: opts ? profiles || (opts ? enable && opts ? flavor)
  ) options.catppuccin;
in
{
  imports = [
    noctalia.homeModules.default
  ];

  options.modules.noctalia.templateIds = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    # Preserve the Qt palette on hosts without a settings file.
    default = [ "qt" ];
    description = "Built-in and community template IDs selected in the host's Noctalia settings.";
  };

  config = lib.mkMerge [
    (lib.mkIf
      (lib.elem osConfig.modules.desktop.environment [
        "niri"
        "umbriel"
      ])
      {
        programs.noctalia.enable = true;
      }
    )
    (lib.mkIf config.programs.noctalia.enable {
      home.packages = with pkgs; [
        ddcutil
        # Required by Noctalia's screen-recording plugin.
        gpu-screen-recorder
      ];
      # Manage Noctalia as a user service so Home Manager's sd-switch restarts it
      # automatically on package upgrades and config/template changes.
      programs.noctalia.systemd.enable = true;

      catppuccin = lib.mapAttrs (
        name: opts:
        lib.mkIf (themedByNoctalia name) (
          if opts ? profiles then
            { profiles.default.enable = false; }
          else
            { enable = false; }
        )
      ) themeModules;

      # Select the generated themes without letting hooks rewrite Nix store files.
      programs.ghostty.settings.theme = lib.mkIf ghosttyTheme "noctalia";
      programs.helix.settings.theme = lib.mkIf helixTheme "noctalia-local";
      programs.yazi.theme.flavor =
        lib.mkIf (hasTemplate "yazi" && config.programs.yazi.enable)
          {
            dark = "noctalia";
            light = "noctalia";
          };
      programs.zed-editor.userSettings.theme =
        lib.mkIf (hasTemplate "zed" && config.programs.zed-editor.enable)
          {
            dark = "Noctalia Dark";
            light = "Noctalia Light";
          };
      home.sessionVariables.GLOW_STYLE = lib.mkIf (hasTemplate "glow") "${config.xdg.configHome}/glow/noctalia.json";
      # Override the old Catppuccin path inherited from long-running terminals.
      # Noctalia merges the theme into Lazygit's main config.
      home.sessionVariables.LG_CONFIG_FILE = lib.mkIf (
        hasTemplate "lazygit" && config.programs.lazygit.enable
      ) "${config.xdg.configHome}/lazygit/config.yml";

      programs.noctalia.settings.theme.templates.user = {
        # The built-in template owns noctalia.toml, the parent of this theme.
        helix-local = lib.mkIf helixTheme {
          input_path = "${./templates/helix.toml}";
          output_path = "$XDG_CONFIG_HOME/helix/themes/noctalia-local.toml";
        };

        # Winc watches themes/*.json and keeps separate dark and light lists.
        winc-dark = {
          input_path = "${./templates/winc-dark.json}";
          output_path = "$XDG_CONFIG_HOME/winc/themes/noctalia-dark.json";
        };
        winc-light = {
          input_path = "${./templates/winc-light.json}";
          output_path = "$XDG_CONFIG_HOME/winc/themes/noctalia-light.json";
        };

        # tuicr loads local themes and their sibling .tmTheme from themes/.
        tuicr = lib.mkIf hasTuicr {
          input_path_modes = {
            dark = "${./templates/tuicr-dark.toml}";
            light = "${./templates/tuicr-light.toml}";
          };
          output_path = "$XDG_CONFIG_HOME/tuicr/themes/noctalia.toml";
        };
        tuicr-syntax = lib.mkIf hasTuicr {
          input_path = "${./templates/tuicr-syntax.tmTheme}";
          output_path = "$XDG_CONFIG_HOME/tuicr/themes/noctalia.tmTheme";
        };
      };
    })
    (lib.mkIf config.programs.noctalia.enable (
      lib.optionalAttrs hasTuicr {
        modules.agents.tuicr.theme = "noctalia";
      }
    ))
  ];
}
