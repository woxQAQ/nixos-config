{
  username,
  pkgs,
  lib,
  config,
  osConfig,
  ...
}:
{
  imports = [
    ./aerospace
  ]
  ++ lib.optional osConfig.modules.darwin.rime.enable ./rime;

  home = {
    homeDirectory = "/Users/${username}";
    stateVersion = "26.05";
    packages = with pkgs; [
      # keep-sorted start
      iina
      localsend
      maccy
      # keep-sorted end
    ];
  };
  programs.mpv = {
    enable = true;
    config = {
      screenshot-format = "webp";
      screenshot-webp-lossless = true;
      screenshot-directory = "${config.home.homeDirectory}/Pictures/Screenshots/mpv";
      screenshot-sw = true;
    };
    scripts = with pkgs.mpvScripts; [
      thumbnail
    ];
  };

  # Home Manager applies the full hidutil mapping at activation and login.
  services.macos-remap-keys = {
    enable = true;
    keyboard = {
      Capslock = "Escape";
      Escape = "Capslock";
    };
  };
  xdg.enable = true;
}
