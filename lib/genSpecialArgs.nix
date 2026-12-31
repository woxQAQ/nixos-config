{
  system,
  username,
  hostname ? username,
  inputs,
  stateVersion,
  mylib,
  ...
}:
let
  valuesPath = ../hosts/${hostname}/values.nix;
  hostValues = if builtins.pathExists valuesPath then import valuesPath else { };
  isDarwin = builtins.match ".*-darwin" system != null;
  # Location of this flake's working checkout on the target machine.
  # Override per host via `dotfilesDir` in hosts/<hostname>/values.nix when
  # the repo lives somewhere other than ~/nixos-config. Existence is verified
  # at activation time (pure evaluation cannot access absolute paths).
  dotfilesDir =
    hostValues.dotfilesDir
      or "${if isDarwin then "/Users" else "/home"}/${username}/nixos-config";
in
inputs
// {
  inherit
    system
    username
    hostname
    stateVersion
    mylib
    hostValues
    dotfilesDir
    ;
}
