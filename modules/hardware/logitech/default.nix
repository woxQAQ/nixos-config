{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkDefault
    mkEnableOption
    mkIf
    mkMerge
    ;

  cfg = config.modules.hardware.logitech;
in
{
  options.modules.hardware.logitech = {
    wireless.enable = mkEnableOption "Logitech wireless receiver udev rules and ltunify";
    solaar = {
      enable = mkEnableOption "Solaar manager for Logitech Lightspeed/Unifying receivers";
      userService.enable = mkEnableOption "Solaar background user service (system tray)";
    };
    gaming.enable = mkEnableOption "libratbag (ratbagd) and Piper for Logitech G gaming mice";
  };

  config = mkMerge [
    (mkIf cfg.wireless.enable {
      hardware.logitech.wireless.enable = true;
    })
    (mkIf cfg.solaar.enable {
      # Enables hardware.logitech.wireless by default (logitech-udev-rules + ltunify).
      # Keep userService off unless requested so Solaar does not contend with
      # ratbagd over HID++ while configuring onboard profiles in Piper.
      programs.solaar = {
        enable = true;
        userService.enable = cfg.solaar.userService.enable;
      };
    })
    (mkIf cfg.gaming.enable {
      # Provide uaccess udev rules for Logitech receivers/mice even without Solaar.
      hardware.logitech.wireless.enable = mkDefault true;

      # D-Bus-activated daemon + ratbagctl CLI; configures HID++ 2.0 onboard
      # profiles (DPI, report rate, buttons, RGB LEDs) for gaming mice such as
      # Logitech G Pro Wireless (046d:4079 wireless / 046d:c088 wired).
      services.ratbagd.enable = true;
      environment.systemPackages = [ pkgs.piper ];
    })
  ];
}
