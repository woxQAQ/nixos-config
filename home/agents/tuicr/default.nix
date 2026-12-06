{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config) catppuccin;
  toml = pkgs.formats.toml { };
in
{
  xdg.configFile."tuicr/config.toml" = lib.mkIf catppuccin.enable {
    source = toml.generate "tuicr-config.toml" {
      theme = "catppuccin-${catppuccin.flavor}";
    };
  };

  programs.nushell.extraConfig =
    lib.mkIf config.programs.nushell.enable # nu
      ''
        use ${./completions.nu} *
      '';
}
