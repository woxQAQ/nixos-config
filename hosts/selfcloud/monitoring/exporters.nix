{ config, ... }:
{
  services.prometheus.exporters.smartctl = {
    enable = true;
    listenAddress = "127.0.0.1";
    devices = map (disk: disk.device) config.services.smartd.devices;
    maxInterval = "5m";
  };

  services.vmagent.prometheusConfig.scrape_configs = [
    {
      job_name = "smartctl";
      scrape_interval = "1m";
      scrape_timeout = "30s";
      static_configs = [
        {
          targets = [
            "127.0.0.1:${toString config.services.prometheus.exporters.smartctl.port}"
          ];
          labels.host = "selfcloud";
        }
      ];
    }
  ];
}
