{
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
  config =
    lib.mkIf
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
      };
}
