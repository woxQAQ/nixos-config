{
  config,
  lib,
  noctalia,
  osConfig,
  pkgs,
  ...
}:
{
  imports = [
    noctalia.homeModules.default
  ];
  config = lib.mkMerge [
    (lib.mkIf
      (lib.elem osConfig.modules.desktop.environment [
        "niri"
        "umbriel"
      ])
      {
        home.packages = with pkgs; [
          ddcutil
          # Required by Noctalia's screen-recording plugin.
          gpu-screen-recorder
        ];
        programs.noctalia.enable = true;
      }
    )
    (lib.mkIf config.programs.noctalia.enable {
      # Winc keeps dark and light custom themes in separate lists and watches
      # themes/*.json for live reloads, so render both variants directly.
      programs.noctalia.settings.theme.templates.user = {
        winc-dark = {
          input_path = "${./templates/winc-dark.json}";
          output_path = "$XDG_CONFIG_HOME/winc/themes/noctalia-dark.json";
        };
        winc-light = {
          input_path = "${./templates/winc-light.json}";
          output_path = "$XDG_CONFIG_HOME/winc/themes/noctalia-light.json";
        };
      };
    })
  ];
}
