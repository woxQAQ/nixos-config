{
  mylib,
  inputs,
  ...
}@args:
let
  name = "selfcloud";
in
{
  nixosConfigurations = {
    "${name}" = mylib.mkHost (
      args
      // {
        username = "woxQAQ";
        hostname = name;
        nixos-modules = [
          ../hosts/${name}
          ../modules/x86_64-linux/system/ssh.nix
          ../modules/public
          # Keep hx as the system editor even without the personal Helix profile.
          { modules.public.systemHelix.enable = true; }
          inputs.agenix.nixosModules.default
          inputs.disko.nixosModules.disko
          ../secrets/linux.nix
        ];
        home-modules = [
          ../home/nixos
          ../home/public/profiles/minimal.nix
          ../home/agents
          {
            modules.public.tuios.enable = false;
            modules.public.helix.enable = false;
          }
        ];
      }
    );
  };
}
