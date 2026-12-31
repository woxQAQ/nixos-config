{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.public.systemHelix;
  editor = if cfg.defaultEditor then "hx" else "nvim";
in
{
  options.modules.public.systemHelix = {
    enable = lib.mkEnableOption "system-wide Helix" // {
      default = true;
    };
    defaultEditor = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      defaultText = lib.literalExpression "config.modules.public.systemHelix.enable";
      description = "Use Helix instead of Neovim for EDITOR and VISUAL system-wide.";
    };
  };

  config = {
    assertions = [
      {
        assertion = cfg.defaultEditor -> cfg.enable;
        message = "systemHelix.defaultEditor requires systemHelix.enable";
      }
    ];
    environment.variables = {
      EDITOR = editor;
      VISUAL = editor;
      SUDO_EDITOR = "nvim --clean";
    };
    environment.systemPackages =
      with pkgs;
      [
        nushell
        neovim

        age
        yq
        tealdeer
        tokei
      ]
      ++ lib.optional cfg.enable helix;
  };
}
