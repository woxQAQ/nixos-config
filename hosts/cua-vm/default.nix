# cua-vm — headless computer-use guest under libvirt on woxQAQ.
# The guest definition itself (domain XML, disk, NIC) is managed by hand in
# virt-manager by decision; only the NixOS configuration inside is tracked
# here. The session side is enabled via outputs/cua-vm.nix's home-modules.
{
  stateVersion,
  username,
  ...
}:
{
  imports = [ ./hardware-configuration.nix ];

  # EFI boot under libvirt (UEFI/OVMF in the guest definition).
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "cua-vm";

  # NAT through the libvirt default network; traffic leaves via the host's
  # TUN proxy, so no proxy stack is needed inside the guest. networkmanager
  # stays on from modules/x86_64-linux/system/net.nix and works fine over
  # the virtio NIC; no static firewall holes are needed (all access is via
  # the sshd port and loopback-bound VNC).

  users.users.${username}.openssh.authorizedKeys.keys = [
    # Same keys as modules/x86_64-linux/system/users.nix; the guest does not
    # import that module because it also wires desktop host membership.
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIErm4Zne8GJFo8zrGYcAyhZqZQbkV4sMlj5k0D+CbelW srkmyk@woxQAQ"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHAVB5rGXF8TrlRrKwRwUGju/yrenIqy78osPf9itUkq root@woxMac"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHOoMXR0qWpbMU+39FsJ9zUiD7q8yGgpG7RYUc3tasPN woxqaq@woxMac"
  ];

  system.stateVersion = stateVersion;
  nixpkgs.config.allowUnfree = true;
}
