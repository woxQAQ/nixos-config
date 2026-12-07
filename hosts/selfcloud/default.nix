{
  pkgs,
  stateVersion,
  username,
  ...
}:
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
  };
  # Keep an interactive terminal for the encrypted agenix identity.
  environment.variables.NIXOS_REBUILD_NO_SYSTEMD_RUN = "1";

  # Allow wheel users to push locally built closures over SSH (nix copy).
  nix.settings.trusted-users = [ "@wheel" ];

  networking.hostName = "selfcloud";
  time.timeZone = "Asia/Shanghai";
  services = {
    openssh.enable = true;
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
