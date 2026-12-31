{
  # Shared by the hub listeners and both OTLP exporters. Hostnames are local
  # policy because Linux uses router DNS and macOS uses mDNS.
  ports = {
    metrics = 8428;
    logs = 9428;
    traces = 10428;
  };

  endpoints = ports: host: {
    metrics = "http://${host}:${toString ports.metrics}/opentelemetry/v1/metrics";
    logs = "http://${host}:${toString ports.logs}/insert/opentelemetry/v1/logs";
    traces = "http://${host}:${toString ports.traces}/insert/opentelemetry/v1/traces";
  };

  tempo = {
    type = "tempo";
    uid = "victoriatraces-metrics";
  };
}
