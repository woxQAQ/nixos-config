{ pkgs, stateVersion, ... }:
{
  imports = [
    ./boot.specified.nix
    ./disko.nix
    ./hardware-configuration.nix

    ./storage.nix
    ./nix.nix
    ./vm.nix
    # ./waydroid-houdini.nix
    ./monitoring.nix
    ../../cert
  ];

  networking.hostName = "woxQAQ";

  # G Pro advertises keyboard capabilities; keyd's wildcard grabs it.
  services.keyd.keyboards.default.ids = [
    "*"
    # 4069 = MX Master 2S (retired but its receiver stays plugged in).
    "-046d:4069"
    # 4079 = G Pro (Lightspeed wireless), c088 = G Pro (wired USB).
    "-046d:4079"
    "-046d:c088"
  ];

  networking.firewall = {
    # Trust all traffic from LAN
    extraInputRules = ''
      ip saddr 192.168.31.0/24 accept
    '';
    # Trust all traffic from Tailscale
    trustedInterfaces = [ "tailscale0" ];
  };

  # Install at the system level so polkitd picks up com.bitwarden.Bitwarden.policy
  # from /run/current-system/sw/share/polkit-1/actions for Polkit unlock.
  environment.systemPackages = [
    pkgs.bitwarden-desktop
  ];

  programs = {
    localsend.enable = true;
    clash-verge = {
      # Keep WebKit and graphics dependencies aligned with the system package set.
      package = pkgs.clash-verge-rev;
      enable = true;
      autoStart = true;
      serviceMode = true;
      tunMode = true;
      group = "wheel";
    };
  };

  system.stateVersion = stateVersion;
  nixpkgs = {
    config = {
      allowUnfree = true;
    };
  };
}
