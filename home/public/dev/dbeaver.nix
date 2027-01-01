{ pkgs, ... }:
{
  imports = [ ./dbeaver-module.nix ];

  programs.dbeaver = {
    enable = true;
    drivers = with pkgs; [ sqlite-jdbc ];
  };
}
