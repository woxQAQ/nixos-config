{ config, pkgs, ... }:
let
  inherit (import ./lib.nix) datasources;
in
{
  # Monitoring hub for the home network: VictoriaMetrics / VictoriaLogs /
  # VictoriaTraces + vmagent + Grafana, with provisioned dashboards and alerts.
  # Remote hosts push OTLP telemetry here and expose node_exporter for scraping.
  imports = [
    ../../../modules/x86_64-linux/services
    ./exporters.nix
    ./alerts.nix
    ./dashboards
  ];

  services.grafana = {
    settings.server = {
      http_addr = "0.0.0.0";
      domain = "grafana.selfcloud.lan";
      root_url = "https://grafana.selfcloud.lan/";
    };

    # Grafana 13 packages the Prometheus datasource as a separate plugin.
    declarativePlugins = [ pkgs.grafanaPlugins.prometheus ];

    # A stable UID keeps provisioned dashboards and alert rules independent of
    # the automatically assigned UIDs of the interactive datasources.
    provision.datasources.settings.datasources = [
      {
        name = datasources.prometheusName;
        inherit (datasources.prometheus) type uid;
        access = "proxy";
        url = "http://127.0.0.1:${toString config.modules.services.monitoring.ports.metrics}";
        editable = false;
      }
    ];
  };

  modules.services.monitoring = {
    enable = true;
    openFirewall = true;
    ports.grafana = 3001;
    scrapeTargets = [
      {
        name = "selfcloud";
        address = "localhost:9100";
      }
      {
        # `.lan` names are resolved by the router's DNS (192.168.31.1).
        name = "woxQAQ";
        address = "woxQAQ.lan:9100";
      }
    ];
  };
}
