{
  lib,
  dLib,
  monitoringLib,
}:
let
  inherit (dLib)
    datasources
    mkDashboard
    mkPanel
    mkTarget
    grid
    ;
  inherit (monitoringLib.storageQueries)
    node
    smart
    attributes
    spaceUsed
    failedUnits
    ;
  datasource = datasources.prometheus;

  panel =
    id: title: type: unit: expression:
    mkPanel {
      inherit
        id
        title
        type
        datasource
        unit
        ;
      gridPos = grid (if lib.mod (id - 1) 2 == 0 then 0 else 12) (
        builtins.div (id - 1) 2 * 8
      ) 12 8;
      fieldConfig.defaults = lib.optionalAttrs (unit == "percentunit") {
        min = 0;
        max = 1;
        thresholds = {
          mode = "absolute";
          steps = [
            {
              color = "green";
              value = null;
            }
            {
              color = "orange";
              value = 0.85;
            }
            {
              color = "red";
              value = 0.95;
            }
          ];
        };
      };
      options = lib.optionalAttrs (type == "stat") { colorMode = "none"; };
      targets = [
        (mkTarget { expr = expression; })
      ];
    };
in
mkDashboard {
  uid = "selfcloud-storage";
  title = "Selfcloud storage";
  tags = [
    "selfcloud"
    "storage"
  ];
  time = {
    from = "now-24h";
    to = "now";
  };
  panels = [
    (panel 1 "RAID degraded disks, 0 = healthy" "stat" "short"
      ''max(node_md_degraded{${node},device="md0"})''
    )
    (panel 2 "Data filesystem used" "gauge" "percentunit" spaceUsed)
    (panel 3 "Disk temperature" "timeseries" "celsius"
      ''smartctl_device_temperature{${smart},temperature_type="current"}''
    )
    (panel 4 "SMART health, 1 = passed" "timeseries" "short"
      "smartctl_device_smart_status{${smart}}"
    )
    (panel 5 "Reallocated, pending and uncorrectable sectors" "timeseries" "short"
      ''${attributes},attribute_id=~"5|187|197|198"}''
    )
    (panel 6 "Head load and spindle start/stop counts" "timeseries" "short"
      ''${attributes},attribute_id=~"4|193"}''
    )
    (panel 7 "Failed storage maintenance units, 0 = healthy" "stat" "short"
      failedUnits
    )
    (panel 8 "SMART exporter available, 1 = healthy" "stat" "short"
      "max(up{${smart}}) or vector(0)"
    )
  ];
}
