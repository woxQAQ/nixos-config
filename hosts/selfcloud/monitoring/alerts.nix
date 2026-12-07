{ config, ... }:
let
  inherit (import ./lib.nix) datasources storageQueries;
  inherit (storageQueries)
    node
    smart
    filesystem
    attributes
    spaceUsed
    failedUnits
    ;
  datasource = datasources.prometheus;
  diskCount = builtins.length config.services.smartd.devices;

  # Instant queries return numeric series; the expression turns each series
  # into a separate alert instance while preserving its disk labels.
  mkStorageAlert =
    {
      uid,
      title,
      severity ? "critical",
      duration,
      expr,
      description,
    }:
    {
      uid = "storage-${uid}";
      inherit title;
      condition = "B";
      for = duration;
      noDataState = "Alerting";
      execErrState = "Alerting";
      labels = {
        host = "selfcloud";
        component = "storage";
        inherit severity;
      };
      annotations = {
        summary = title;
        inherit description;
        __dashboardUid__ = "selfcloud-storage";
        __panelId__ = "1";
      };
      data = [
        {
          refId = "A";
          datasourceUid = datasource.uid;
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          model = {
            inherit datasource expr;
            refId = "A";
            instant = true;
            range = false;
            intervalMs = 60000;
            maxDataPoints = 43200;
          };
        }
        {
          refId = "B";
          datasourceUid = "__expr__";
          relativeTimeRange = {
            from = 0;
            to = 0;
          };
          model = {
            datasource = {
              type = "__expr__";
              uid = "__expr__";
            };
            refId = "B";
            type = "math";
            expression = "$A > 0";
          };
        }
      ];
    };
in
{
  services.grafana.provision.alerting.rules.settings.groups = [
    {
      orgId = 1;
      name = "selfcloud-storage";
      folder = "Selfcloud";
      interval = "1m";
      rules = map mkStorageAlert [
        {
          uid = "node-unavailable";
          title = "Storage node metrics unavailable";
          duration = "5m";
          expr = "1 - (max(up{${node}}) or vector(0))";
          description = "The node exporter cannot be scraped; RAID and mount status cannot be evaluated.";
        }
        {
          uid = "smart-unavailable";
          title = "SMART exporter unavailable";
          duration = "5m";
          expr = "1 - (max(up{${smart}}) or vector(0))";
          description = "The SMART exporter cannot be scraped.";
        }
        {
          uid = "smart-missing";
          title = "Expected disk SMART metrics missing";
          duration = "10m";
          expr = "${toString diskCount} - (count(smartctl_device_smart_status{${smart}}) or vector(0))";
          description = "At least one configured disk has no SMART health metric; inspect device availability and exporter logs.";
        }
        {
          uid = "raid-degraded";
          title = "RAID unavailable or degraded";
          duration = "2m";
          expr = ''max(node_md_degraded{${node},device="md0"}) or vector(1)'';
          description = "md0 is missing or has fewer active members than required.";
        }
        {
          uid = "mount-missing";
          title = "Data filesystem not mounted";
          duration = "2m";
          expr = "1 - (max(node_filesystem_mount_info{${filesystem}}) or vector(0))";
          description = "The expected /mnt/data mount is absent.";
        }
        {
          uid = "readonly";
          title = "Data filesystem is read-only";
          duration = "2m";
          expr = "max(node_filesystem_readonly{${filesystem}}) or vector(0)";
          description = "Btrfs may have remounted read-only after an error; inspect kernel logs.";
        }
        {
          uid = "space-warning";
          title = "Data filesystem over 85% used";
          severity = "warning";
          duration = "15m";
          expr = "(${spaceUsed}) > bool 0.85";
          description = "Free space is below 15%; plan cleanup or expansion.";
        }
        {
          uid = "space-critical";
          title = "Data filesystem over 95% used";
          duration = "5m";
          expr = "(${spaceUsed}) > bool 0.95";
          description = "Free space is below 5%; reduce writes and recover free space.";
        }
        {
          uid = "smart-failed";
          title = "Disk SMART health failed";
          duration = "5m";
          expr = "1 - smartctl_device_smart_status{${smart}}";
          description = "A disk reports SMART health failure; inspect its detailed SMART report.";
        }
        {
          uid = "sectors-warning";
          title = "Disk has reallocated or reported uncorrectable sectors";
          severity = "warning";
          duration = "10m";
          expr = ''${attributes},attribute_id=~"5|187"}'';
          description = "A disk has historical media defects. Track the count and plan replacement; this does not imply a new error.";
        }
        {
          uid = "sectors-critical";
          title = "Disk has pending or offline uncorrectable sectors";
          duration = "5m";
          expr = ''${attributes},attribute_id=~"197|198"}'';
          description = "A disk has unresolved sector errors; verify backups and inspect the disk.";
        }
        {
          uid = "temperature";
          title = "Disk temperature above 50 C";
          severity = "warning";
          duration = "15m";
          expr = ''smartctl_device_temperature{${smart},temperature_type="current"} > bool 50'';
          description = "Check airflow and sustained I/O load.";
        }
        {
          uid = "monitors-stopped";
          title = "SMART or RAID monitor not running";
          duration = "5m";
          expr = ''2 - (sum(node_systemd_unit_state{${node},state="active",name=~"smartd[.]service|mdmonitor[.]service"}) or vector(0))'';
          description = "Both smartd and mdmonitor must remain active; inspect their service state and journal.";
        }
        {
          uid = "maintenance-failed";
          title = "Storage maintenance service failed";
          duration = "2m";
          expr = failedUnits;
          description = "A storage check, scrub, SMART monitor, MD monitor or initialization unit failed; inspect systemctl --failed and its journal.";
        }
      ];
    }
  ];
}
