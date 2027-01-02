{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config) catppuccin;
  cfg = config.modules.agents.tuicr;
  toml = pkgs.formats.toml { };
in
{
  options.modules.agents.tuicr.theme = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = if catppuccin.enable then "catppuccin-${catppuccin.flavor}" else null;
    description = "Color theme name written to tuicr's config.toml.";
  };

  config = {
    xdg.configFile."tuicr/config.toml" = lib.mkIf (cfg.theme != null) {
      source = toml.generate "tuicr-config.toml" {
        inherit (cfg) theme;
      };
    };

    programs.nushell.extraConfig =
      lib.mkIf config.programs.nushell.enable # nu
        ''
          use ${./completions.nu} *
        '';
  };
}
