{ username, ... }:
let
  sshKeys = import ../../../lib/ssh-keys.nix;
in
{
  users.users.${username} = {
    home = "/home/${username}";
    isNormalUser = true;
    extraGroups = [
      "wireshark"
      "samba"
      "input"
      "networkmanager"
      "wheel"
      "audio"
      "pipewire"
      "docker"
      "kvm"
      "libvirtd"
    ];
    openssh.authorizedKeys.keys = sshKeys.allUserKeys;
  };
  nix.settings.allowed-users = [ username ];
}
