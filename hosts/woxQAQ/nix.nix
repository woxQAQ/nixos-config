{ lib, ... }:
{
  nix.settings = {
    # Explicit priorities prefer mainland mirrors for cache.nixos.org-signed paths
    # while preserving the shared third-party caches from modules/public/system.nix.
    substituters = lib.mkForce [
      "https://mirrors.ustc.edu.cn/nix-channels/store?priority=10"
      "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store?priority=20"
      "https://cache.nixos.org?priority=40"
      "https://woxqaq.cachix.org?priority=50"
      "https://nix-community.cachix.org?priority=60"
      "https://cache.numtide.com?priority=70"
      "https://catppuccin.cachix.org?priority=80"
    ];
    connect-timeout = 5;
    stalled-download-timeout = 20;
  };
}
