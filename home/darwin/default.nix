{
  username,
  pkgs,
  lib,
  config,
  osConfig,
  nixpkgs-fast,
  ...
}:
let
  # nixpkgs-darwin's zotero 10.0.4 uses Firefox ESR 153, which Zotero cannot
  # consume; nixpkgs-fast ships 10.0.9 against Firefox ESR 140, which reached
  # EOL on 2026-10-13. Scope the insecure-package allowance strictly to zotero.
  inherit
    (import nixpkgs-fast {
      inherit (pkgs.stdenv.hostPlatform) system;
      config = {
        allowUnfree = true;
        permittedInsecurePackages = [
          "firefox-esr-140-bin-unwrapped-140.17.0esr"
        ];
      };
    })
    zotero
    ;
in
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
      zotero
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

  services.macos-remap-keys = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    keyboard = {
      Capslock = "Escape";
      Escape = "Capslock";
    };
  };
  xdg.enable = true;
}
