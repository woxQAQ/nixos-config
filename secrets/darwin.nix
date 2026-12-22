{
  lib,
  pkgs,
  config,
  secrets,
  ...
}:
let
  hasNixAccessTokens = builtins.pathExists "${secrets}/nix-access-tokens.age";
in
{
  launchd.daemons."activate-agenix".serviceConfig =
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
      {
        StandardErrorPath = "/Library/Logs/org.nixos.activate-agenix.stderr.log";
        StandardOutPath = "/Library/Logs/org.nixos.activate-agenix.stdout.log";
      };

  # Decrypt host secrets non-interactively with the machine's own SSH host key.
  age.identityPaths = [
    "/etc/ssh/ssh_host_ed25519_key"
  ];

  age.secrets = lib.optionalAttrs hasNixAccessTokens {
    "nix-access-tokens" = {
      file = "${secrets}/nix-access-tokens.age";
      mode = "0440";
      owner = "root";
      group = "staff";
    };
  };

  nix.extraOptions = lib.mkIf hasNixAccessTokens (
    lib.mkAfter "!include ${config.age.secrets."nix-access-tokens".path}"
  );
}
