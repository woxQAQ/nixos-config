{
  pkgs,
  mylib,
  ...
}:
let
  # waydroid-helper >= 0.3.0 needs GTK >= 4.24 for its Casilda embedded window;
  # switch back to pkgs once the main nixpkgs input moves past GTK 4.24.
  waydroid-helper =
    (mylib.mkGithubMirror pkgs.fast).callPackage ../../pkg/waydroid-helper
      { };
in
{
  environment.systemPackages = with pkgs; [
    docker-compose
    bindfs
    android-tools
    waydroid-helper
  ];
  systemd = {
    packages = [ waydroid-helper ];
    services.waydroid-mount.wantedBy = [ "multi-user.target" ];
  };

  programs = {
    virt-manager.enable = true;
  };
  virtualisation = {
    waydroid.enable = true;
    libvirtd = {
      enable = true;
      qemu = {
        package = pkgs.qemu_kvm;
        swtpm.enable = true;
      };
    };
    containers = {
      enable = true;
    };
    docker = {
      enable = true;
      autoPrune.enable = true;
      daemon.settings = {
        "features" = {
          "containerd-snapshotter" = true;
        };
      };

      enableOnBoot = true;
    };
  };
}
