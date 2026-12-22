{
  pkgs,
  stateVersion,
  username,
  ...
}:
let
  sshKeys = import ../../lib/ssh-keys.nix;
in
{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
    ./storage.nix
    ./services
    ./resource.nix
    ./monitoring
    ../../cert
  ];

  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  users.users.${username} = {
    home = "/home/${username}";
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = sshKeys.allUserKeys;
  };

  # Allow wheel users to push locally built closures over SSH (nix copy).
  nix.settings.trusted-users = [ "@wheel" ];

  networking.hostName = "selfcloud";
  time.timeZone = "Asia/Shanghai";
  services = {
    prometheus.exporters.node = {
      enable = true;
      openFirewall = true;
      enabledCollectors = [
        "systemd"
        "processes"
      ];
    };
  };

  environment.systemPackages = with pkgs; [
    pciutils
  ];

  system.stateVersion = stateVersion;
}
