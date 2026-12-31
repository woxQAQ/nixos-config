{
  inputs,
  lib,
  system ? "x86_64-linux",
  username,
  hostname ? username,
  mylib,
  stateVersion,
  home-modules ? [ ],
  nixos-modules,
  ...
}:
let
  inherit (inputs) home-manager nixpkgs;
  genSpecialArgs = import ./genSpecialArgs.nix;
  overlaysFunctions = import ../overlays { inherit inputs; };
  specialArgs = genSpecialArgs {
    inherit
      inputs
      system
      username
      hostname
      stateVersion
      mylib
      ;
  };
in
nixpkgs.lib.nixosSystem {
  inherit system specialArgs;
  modules =
    nixos-modules
    ++ [
      ({ pkgs, ... }: {
        _module.args = {
          inherit inputs;
          # Compatibility for the legacy WSL module. Use pkgs.unstable directly elsewhere.
          unstable-pkg = pkgs.unstable;
        };
      })
      {
        nixpkgs = {
          config.allowUnfree = true;
          overlays = builtins.attrValues overlaysFunctions;
        };
      }
    ]
    ++ (lib.optionals ((lib.lists.length home-modules) > 0) [
      home-manager.nixosModules.home-manager
      {
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          backupFileExtension = "hmbak";
          sharedModules = [
            ../pkg/dbeaver-bin/module.nix
            ../pkg/raft-desktop/module.nix
          ];

          extraSpecialArgs = specialArgs;
          users.${username}.imports = home-modules;
        };
      }
    ]);
}
