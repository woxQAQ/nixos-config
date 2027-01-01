{ config, lib, ... }:
let
  cfg = config.modules.desktop.game;
in
{
  config = lib.mkIf cfg.enable {
    programs.gamescope = {
      enable = true;
      capSysNice = false;
      args = [
        "--expose-wayland"
      ];
    };
    programs.steam.gamescopeSession.enable = true;
  };
}
