{ config, username, ... }:
let
  monitoring = import ../../lib/monitoring.nix;
  collector = config.modules.services.otelcol;
in
{
  # Client side of the monitoring setup: the hub (VictoriaMetrics family and
  # Grafana) runs on selfcloud. This host runs a local OTLP gateway so
  # flclash-collector can ship telemetry in OTLP/JSON and otelcol forwards
  # OTLP/protobuf batches to selfcloud over the LAN.
  modules.services.flclashCollector = {
    enable = true;
    user = username;
    otlpEndpoint = "http://${collector.listenAddress}:${toString collector.httpPort}";
  };

  modules.services.otelcol = {
    enable = true;
    # selfcloud.local is published over mDNS by avahi on selfcloud.
    endpoints = monitoring.endpoints monitoring.ports "selfcloud.local";
  };
}
