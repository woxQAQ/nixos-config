{
  # Per-machine user SSH public keys authorized to log into personal hosts.
  # Keep one key per device so a lost machine can be revoked independently.
  userKeys = {
    nixos-woxQAQ = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIErm4Zne8GJFo8zrGYcAyhZqZQbkV4sMlj5k0D+CbelW srkmyk@woxQAQ";
    darwin-woxQAQ = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHOoMXR0qWpbMU+39FsJ9zUiD7q8yGgpG7RYUc3tasPN woxqaq@woxMac";
  };

  allUserKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIErm4Zne8GJFo8zrGYcAyhZqZQbkV4sMlj5k0D+CbelW srkmyk@woxQAQ"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHOoMXR0qWpbMU+39FsJ9zUiD7q8yGgpG7RYUc3tasPN woxqaq@woxMac"
  ];
}
