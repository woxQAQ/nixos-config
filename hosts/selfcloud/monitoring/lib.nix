{
  # Shared Grafana datasource references used across provisioning, alerts, and dashboards.
  datasources = {
    prometheusName = "Selfcloud metrics";
    prometheus = {
      type = "prometheus";
      uid = "selfcloud-metrics";
    };
    tempo = {
      type = "tempo";
      uid = "victoriatraces-metrics";
    };
    logs = {
      type = "victoriametrics-logs-datasource";
      uid = "\${logsDatasource}";
    };
  };

  # Shared PromQL selectors and expressions for selfcloud storage monitoring,
  # keeping dashboards and alert rules in sync.
  storageQueries = rec {
    node = ''host="selfcloud",job="node-exporter"'';
    smart = ''host="selfcloud",job="smartctl"'';
    filesystem = ''${node},mountpoint="/mnt/data"'';
    attributes = ''smartctl_device_attribute{${smart},attribute_value_type="raw"'';
    maintenance = ''${node},state="failed",name=~"storage-.*[.]service|btrfs-scrub@.*[.]service|smartd[.]service|mdmonitor[.]service"'';
    spaceUsed = "1 - node_filesystem_avail_bytes{${filesystem}} / node_filesystem_size_bytes{${filesystem}}";
    failedUnits = "max(node_systemd_unit_state{${maintenance}}) or vector(0)";
  };
}
