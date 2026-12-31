{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.modules.public.terminal) emulators;
  preferred = lib.head emulators;
  noctalia = config.programs.noctalia.enable;
  shell = lib.getExe' config.programs.noctalia.package "noctalia";
in
{
  # All compositors use the first configured terminal and its actual package.
  _module.args.desktopCommands = {
    terminal =
      if emulators == [ ] then
        null
      else
        lib.getExe' config.programs.${preferred}.package preferred;
    inherit noctalia;
    launcher =
      if noctalia then
        "${shell} msg panel-toggle launcher"
      else
        lib.getExe pkgs.fuzzel;
    lock =
      if noctalia then "${shell} msg session lock" else lib.getExe pkgs.swaylock;
    brighter =
      if noctalia then
        "${shell} msg brightness-up current 10%"
      else
        "${lib.getExe pkgs.brightnessctl} set +10%";
    dimmer =
      if noctalia then
        "${shell} msg brightness-down current 10%"
      else
        "${lib.getExe pkgs.brightnessctl} set 10%-";
  };

  imports = [
    # keep-sorted start block=yes
    ./base.nix
    ./browsers
    ./cursor.nix
    ./fcitx
    ./game.nix
    ./gtk.nix
    ./mpv.nix
    ./pkgs.nix
    ./qt.nix
    ./xdg.nix
    # keep-sorted end
  ];
}
