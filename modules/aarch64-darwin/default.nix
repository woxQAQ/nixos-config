{ ... }:
{
  imports = [
    ./fonts.nix
    ./security.nix
    ./system.nix
    ./brew.nix
    ./camera-push.nix
    ./flclash.nix
    ./rime.nix
    ./packages.nix
    ./services
    ./users.nix
  ];
}
