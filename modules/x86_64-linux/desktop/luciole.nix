{
  config,
  lib,
  luciole,
  username,
  ...
}:
let
  _env = config.modules.desktop.environment;
  useNoctalia = lib.attrByPath [
    "home-manager"
    "users"
    username
    "programs"
    "noctalia"
    "enable"
  ] (_env == "niri" || _env == "umbriel") config;
  enabled = _env == "umbriel" && useNoctalia;
in
{
  imports = [
    luciole.nixosModules.default
  ];

  config = lib.mkMerge [
    {
      programs.luciole.enable = lib.mkDefault enabled;
    }
    (lib.mkIf config.programs.luciole.enable {
      xdg.portal = {
        extraPortals = lib.optional (
          config.programs.luciole.package != null
        ) config.programs.luciole.package;
        config.umbriel."org.freedesktop.impl.portal.FileChooser" = [
          "luciole"
          "gtk"
        ];
      };
    })
  ];
}
