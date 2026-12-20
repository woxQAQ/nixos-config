{ config, lib, ... }:
let
  useNoctalia =
    config.programs.noctalia.enable
    && lib.elem "qt" config.modules.noctalia.templateIds;
  qtctSettings = qtct: {
    Appearance = {
      custom_palette = useNoctalia;
      style = "Fusion";
      icon_theme = "Adwaita";
    }
    // lib.optionalAttrs useNoctalia {
      color_scheme_path = "${config.xdg.configHome}/${qtct}/colors/noctalia.conf";
    };
  };
in
{
  # Use Noctalia's palette when enabled, otherwise keep Fusion's built-in colors.
  catppuccin.kvantum.enable = false;
  qt = {
    enable = true;
    platformTheme.name = "qtct";
    style.name = "Fusion";
    qt5ctSettings = qtctSettings "qt5ct";
    qt6ctSettings = qtctSettings "qt6ct";
  };
}
