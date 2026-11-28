{
  mylib,
  ...
}@args:
let
  name = "cua-vm";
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
          ../modules/x86_64-linux/packages
          ../modules/x86_64-linux/system
          ../modules/x86_64-linux/services
          ../modules/public
          {
            # Headless computer-use guest; timezone follows the proxy exit
            # region instead of Asia/Shanghai.
            modules.services.computerUse.enable = true;
            modules.services.computerUse.proxyRegion = "us";
          }
        ];
        home-modules = [
          ../home/nixos
          ../home/public/profiles/developer.nix
          ../home/nixos/computer-use.nix
          {
            modules.computerUse.enable = true;
            modules.computerUse.vnc = true;
            # tuios is a terminal-multiplexer tool for interactive desktop
            # hosts; the guest has no interactive terminal workflow.
            modules.public.tuios.enable = false;
          }
        ];
      }
    );
  };
}
