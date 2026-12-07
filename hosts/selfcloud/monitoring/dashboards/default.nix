{ lib, pkgs, ... }:
let
  monitoringLib = import ../lib.nix;
  dLib = import ./lib.nix { inherit lib monitoringLib; };
  dashboardNames = [
    "flclash"
    "hidpipe"
    "magpie"
    "node-exporter"
    "storage"
  ];
  dashboards = lib.genAttrs dashboardNames (
    name:
    import ./${name}.nix {
      inherit
        lib
        dLib
        monitoringLib
        ;
    }
  );
in
{
  services.grafana.provision.dashboards.settings.providers = [
    {
      name = "selfcloud";
      orgId = 1;
      folder = "Selfcloud";
      type = "file";
      disableDeletion = true;
      options.path = pkgs.linkFarm "selfcloud-dashboards" (
        lib.mapAttrsToList (name: dashboard: {
          name = "${name}.json";
          path = pkgs.writeText "${name}.json" (builtins.toJSON dashboard);
        }) dashboards
      );
    }
  ];
}
