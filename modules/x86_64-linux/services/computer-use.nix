# System side of the headless computer-use environment. The user side
# (Xvfb/i3 session, services, browser flags) lives in home/nixos/computer-use.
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

    # Align timezone, locale, and NTP with the proxy exit region so the guest
    # does not leak China-specific defaults behind a US/JP egress IP.
    time.timeZone = lib.mkForce timeZone;
    i18n.defaultLocale = lib.mkForce "en_US.UTF-8";
    i18n.extraLocaleSettings = lib.mkForce { };
    networking.timeServers = lib.mkForce [
      "0.nixos.pool.ntp.org"
      "1.nixos.pool.ntp.org"
      "2.nixos.pool.ntp.org"
      "3.nixos.pool.ntp.org"
    ];

    # Ship a stock-looking Linux desktop font set rather than the host's
    # personal custom fonts (e.g. lxgw-wenkai, chillround, ioskeley): sparse
    # fonts look headless, while rare personal fonts create a unique browser
    # fingerprint.
    fonts = {
      fontDir.enable = true;
      packages = with pkgs; [
        dejavu_fonts
        liberation_ttf
        cantarell-fonts
        ubuntu-classic
        font-awesome

        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-cjk-serif
        noto-fonts-color-emoji
      ];
    };
  };
}
