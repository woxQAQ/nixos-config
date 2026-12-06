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
          ../modules/x86_64-linux/services
          {
            # Headless computer-use guest; timezone, locale, and NTP align with
            # the proxy exit region instead of the workstation's China defaults.
            modules.services.computerUse.enable = true;
            modules.services.computerUse.proxyRegion = "us";
          }
        ];
        home-modules = [
          ../home/nixos
          ../home/nixos/computer-use
          {
            modules.computerUse.enable = true;
            modules.computerUse.vnc = true;
          }
        ];
      }
    );
  };
}
