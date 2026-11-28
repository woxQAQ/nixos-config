# System side of the headless computer-use environment. The user side
# (Xvfb/i3 session, services, browser flags) lives in home/nixos/computer-use.nix.
{
  config,
  lib,
  pkgs,
  username,
  ...
}:
let
  cfg = config.modules.services.computerUse;

  # Keep the guest timezone consistent with the proxy exit region: a
  # China-based timezone behind a US/JP exit IP is an automation signal.
  # woxQAQ routes guest NAT traffic through its TUN-mode proxy, so the
  # region here should match the proxy's active exit node.
  timeZone =
    if cfg.proxyRegion == "jp" then "Asia/Tokyo" else "America/Los_Angeles";
in
{
  options.modules.services.computerUse = {
    enable = lib.mkEnableOption "headless computer-use environment (X11 + desktop automation)";
    proxyRegion = lib.mkOption {
      type = lib.types.enum [
        "us"
        "jp"
      ];
      default = "us";
      description = "Proxy exit region; keeps the timezone consistent with the egress IP.";
    };
  };

  config = lib.mkIf cfg.enable {
    # User services (Xvfb, i3, the driver) run without a login session.
    users.users.${username}.linger = true;

    # computer-use-linux reads the AT-SPI accessibility tree.
    services.gnome.at-spi2-core.enable = true;

    # Browsers keep profile/preferences in dconf.
    programs.dconf.enable = true;

    # Mesa userspace for software GL under Xvfb.
    hardware.graphics.enable = true;

    time.timeZone = lib.mkForce timeZone;

    # A sparse font set is itself a browser fingerprinting signal, so ship
    # the same rich font set as the desktop. Kept in sync with
    # modules/x86_64-linux/desktop/fonts.nix (that list also drives fontconfig
    # defaults and kmscon, which the VM does not use; extracting a shared
    # list would touch existing hosts' evaluation and is deliberately not
    # done here).
    fonts.packages = with pkgs; [
      # icon fonts
      material-icons
      material-design-icons
      font-awesome

      # normal fonts
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      noto-fonts-monochrome-emoji
      noto-fonts-cjk-serif

      source-sans
      source-serif
      source-han-sans
      source-han-serif

      # nerdfonts
      nerd-fonts.symbols-only
      nerd-fonts.hack
      maple-mono.NF-CN
      ioskeley-chillround

      b612
      comic-neue
      lxgw-wenkai-screen
      inter-noto-sans-sc
      chillroundf
    ];
  };
}
