{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.modules.desktop.game.enable {
    environment.systemPackages = [ pkgs.dolphin-emu ];
    services.udev.packages = [ pkgs.dolphin-emu ];
  };
}
