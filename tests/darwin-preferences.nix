{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  check =
    _: host:
    let
      inherit (host.config.system) defaults keyboard;
      home = builtins.head (builtins.attrValues host.config.home-manager.users);
      remap = home.services.macos-remap-keys;
      raw = defaults.CustomUserPreferences."com.apple.finder" or { };
      duplicate = lib.filterAttrs (
        name: _: (defaults.finder.${name} or null) != null
      ) raw;
    in
    assert !keyboard.enableKeyMapping && remap.enable;
    assert
      remap.keyboard.Capslock == "Escape" && remap.keyboard.Escape == "Capslock";
    assert lib.assertMsg (duplicate == { })
      "Finder preferences set twice: ${lib.concatStringsSep ", " (builtins.attrNames duplicate)}";
    true;
in
lib.mapAttrs check flake.darwinConfigurations
