{ lib, ... }:
{
  imports = [
    ./developer.nix
    ../dev/dbeaver.nix
    ../media.nix
    ../raft-desktop.nix
  ];

  modules.public = {
    zed.enable = lib.mkDefault true;
    terminal.emulators = lib.mkDefault [ "kitty" ];
  };
}
