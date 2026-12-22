{
  lib,
  secrets,
  config,
  ...
}:
let
  hasNixAccessTokens = builtins.pathExists "${secrets}/nix-access-tokens.age";
in
{
  # Decrypt host secrets non-interactively with the machine's own SSH host key.
  age.identityPaths = [
    "/etc/ssh/ssh_host_ed25519_key"
  ];

  age.secrets = lib.optionalAttrs hasNixAccessTokens {
    "nix-access-tokens" = {
      file = "${secrets}/nix-access-tokens.age";
      mode = "0440";
      owner = "root";
      group = "wheel";
    };
  };

  nix.extraOptions = lib.mkIf hasNixAccessTokens (
    lib.mkAfter "!include ${config.age.secrets."nix-access-tokens".path}"
  );
}
