{
  config,
  lib,
  umbriel,
  ...
}:
let
  enabled = config.modules.desktop.environment == "umbriel";
in
{
  imports = [
    umbriel.nixosModules.default
  ];
  config = lib.mkIf enabled {
    programs.umbriel.enable = true;
    # External monitor brightness is controlled over DDC/CI via I²C.
    hardware.i2c.enable = true;
  };
}
