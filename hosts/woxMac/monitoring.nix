{ config, username, ... }:
let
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
    endpoints = {
      # selfcloud.local is published over mDNS by avahi on selfcloud.
      metrics = "http://selfcloud.local:8428/opentelemetry/v1/metrics";
      logs = "http://selfcloud.local:9428/insert/opentelemetry/v1/logs";
      traces = "http://selfcloud.local:10428/insert/opentelemetry/v1/traces";
    };
  };
}
