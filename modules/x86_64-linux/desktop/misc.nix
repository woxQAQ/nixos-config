{
  config,
  lib,
  pkgs,
  ...
}:
{
  # programs = {
  #   dconf.enable = true;
  #   thunar = {
  #     enable = true;
  #     plugins = with pkgs; [
  #       thunar-archive-plugin
  #       thunar-volman
  #       thunar-media-tags-plugin
  #     ];
  #   };
  # file-roller = {
  #   enable = true;
  #   package = pkgs.file-roller;
  # };
  # };
  environment.systemPackages =
    with pkgs;
    [
      file-roller
    ]
    ++ lib.optional (!config.programs.luciole.enable) nautilus;
  # GVfs spawns wsdd to discover SMB servers on the local network.
  systemd.user.services.gvfs-daemon.path = [ pkgs.wsdd ];

  security.sudo.keepTerminfo = true;
  services = {
    gvfs.enable = true; # Mount, trash, and other functionalities
    tumbler.enable = true; # Thumbnail support for images
    dbus.enable = true;

    keyd = {
      enable = true;
      keyboards.default.settings = {
        main = {
          capslock = "overload(control, esc)";
          esc = "capslock";
        };
      };
    };
  };

}
