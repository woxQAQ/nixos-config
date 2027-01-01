{
  lib,
  ...
}:
let
  catalog = import ./catalog.nix;
in
{
  options.modules.agents = {
    cli = lib.mkOption {
      type = lib.types.listOf (lib.types.enum catalog.cliNames);
      default = [ ];
      description = ''
        Additional CLI coding agents to install on this host on top of the
        common base (`pi`, skills, `tuicr`, and the shared toolchain).
      '';
    };

    desktop = lib.mkOption {
      type = lib.types.listOf (lib.types.enum catalog.desktopNames);
      default = [ ];
      description = ''
        Desktop agent applications and orchestrators to install on this host.
        Linux-only entries (`delta`) are skipped automatically on Darwin.
      '';
    };

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = ''
        Extra packages appended to home.packages for this host.
      '';
    };

    artideck = {
      enable =
        (lib.mkEnableOption "Artideck CLI, browser extension, and enabled-agent hook integrations")
        // {
          default = true;
        };
    };
  };
}
