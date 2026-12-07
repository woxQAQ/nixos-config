{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.flclash;
in
{
  options.modules.flclash = {
    enable = lib.mkEnableOption "FlClash proxy client";

    package = lib.mkPackageOption pkgs "flclash" { };

    authorizeCore = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Set `root:admin` ownership and `4750` setuid permissions on
        `/Applications/Nix Apps/FlClash.app/Contents/MacOS/FlClashCore` during
        activation so TUN mode works without prompting via osascript.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];

    # nix-darwin's `applications` activation script rsyncs app bundles from
    # environment.systemPackages into `/Applications/Nix Apps` with `--chmod=-w`.
    # Re-apply FlClash's expected TUN elevation mode (`chown root:admin && chmod 4750`)
    # immediately after that sync.
    system.activationScripts.applications.text = lib.mkIf cfg.authorizeCore (
      lib.mkAfter ''
        flclashCore="/Applications/Nix Apps/FlClash.app/Contents/MacOS/FlClashCore"
        if [ -f "$flclashCore" ]; then
          chown root:admin "$flclashCore"
          chmod 4750 "$flclashCore"
        fi
      ''
    );
  };
}
