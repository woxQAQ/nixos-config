# cua-vm — declarative headless computer-use QEMU VM.
#
# Built directly on NixOS's qemu-vm.nix so the guest mounts the host's
# /nix/store read-only and keeps only mutable state (/home, /var) in a sparse
# qcow2 image. No ISO installation, no static libvirt DHCP IP, and easy
# reset/ephemeral runs via `just cua-vm*`.
{
  modulesPath,
  stateVersion,
  username,
  ...
}:
let
  sshKeys = import ../../lib/ssh-keys.nix;
in
{
  imports = [ "${modulesPath}/virtualisation/qemu-vm.nix" ];

  virtualisation = {
    memorySize = 8192;
    cores = 4;
    # Sparse qcow2 for mutable state (/home browser profile, /var); /nix/store
    # comes read-only from the host.
    diskSize = 16384;
    # Pure headless guest; desktop lives inside Xvfb + i3 and is inspected
    # over SSH-tunneled x11vnc when needed.
    graphics = false;
    # Loopback-only SSH forward so host harnesses reach a fixed address
    # (127.0.0.1:2222) without DHCP discovery or LAN exposure.
    forwardPorts = [
      {
        from = "host";
        proto = "tcp";
        host.address = "127.0.0.1";
        host.port = 2222;
        guest.port = 22;
      }
    ];
  };

  # QEMU SLIRP user-mode networking originates sockets from the host QEMU
  # process, so egress traffic traverses the host's TUN proxy transparently
  # without running a proxy stack inside the guest.
  networking = {
    hostName = "cua-vm";
    useDHCP = true;
    firewall = {
      enable = true;
      allowPing = false;
      allowedTCPPorts = [ 22 ];
    };
  };

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      X11Forwarding = false;
      AllowUsers = [ username ];
    };
  };

  users.users.${username} = {
    isNormalUser = true;
    home = "/home/${username}";
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = sshKeys.allUserKeys;
  };

  security.sudo.wheelNeedsPassword = false;
  boot.tmp.cleanOnBoot = true;
  documentation.nixos.enable = false;

  system.stateVersion = stateVersion;
}
