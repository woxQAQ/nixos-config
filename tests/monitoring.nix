# Integration tests for modules/x86_64-linux/services/monitoring.
#
# Run with:
#   nix eval --impure --json --expr 'import ./tests/monitoring.nix { flake = builtins.getFlake (toString ./.); }'
#
# Fixtures are minimal NixOS systems; they only evaluate module composition,
# so nothing here proves a running service.
{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;

  mkFixture =
    module:
    lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ../modules/x86_64-linux/services
        module
        {
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "/dev/invalid";
            fsType = "ext4";
          };
          system.stateVersion = "26.05";
        }
      ];
    };

  disabled = mkFixture { };

  hub = mkFixture {
    modules.services.monitoring = {
      enable = true;
      openFirewall = true;
      scrapeTargets = [
        {
          name = "selfcloud";
          address = "localhost:9100";
        }
        {
          name = "woxQAQ";
          address = "woxQAQ.lan:9100";
        }
      ];
    };
  };
  hubConfig = hub.config;

  storage = mkFixture {
    modules.services.monitoring = {
      enable = true;
      dataDir = "/data/apps";
    };
  };
  storageConfig = storage.config;

  customPorts = mkFixture {
    modules.services.monitoring = {
      enable = true;
      ports.metrics = 18428;
    };
  };
  customConfig = customPorts.config;

  monitoring = import ../lib/monitoring.nix;
  datasources =
    cfg: cfg.services.grafana.provision.datasources.settings.datasources;
  byName =
    cfg: lib.listToAttrs (map (ds: lib.nameValuePair ds.name ds) (datasources cfg));
  sources = byName hubConfig;
  deployedPorts =
    flake.nixosConfigurations.selfcloud.config.modules.services.monitoring.ports;
in
{
  disabled =
    assert lib.assertMsg (
      !disabled.config.services.victoriametrics.enable
      && !disabled.config.services.victorialogs.enable
      && !disabled.config.services.victoriatraces.enable
      && !disabled.config.services.vmagent.enable
      && !disabled.config.services.grafana.enable
    ) "disabled: every hub service must stay off";
    true;

  hub =
    assert lib.assertMsg (
      hubConfig.services.victoriametrics.listenAddress == "0.0.0.0:8428"
      && hubConfig.services.victorialogs.listenAddress == "0.0.0.0:9428"
      && hubConfig.services.victoriatraces.listenAddress == "0.0.0.0:10428"
    ) "hub: the VictoriaMetrics family must bind the public ports";
    assert lib.assertMsg (
      hubConfig.services.vmagent.remoteWrite.url
      == "http://127.0.0.1:8428/api/v1/write"
    ) "hub: vmagent must remote-write into the local VictoriaMetrics";
    assert lib.assertMsg
      (
        hubConfig.services.vmagent.prometheusConfig.scrape_configs == [
          {
            job_name = "node-exporter";
            static_configs = [
              {
                targets = [ "localhost:9100" ];
                labels.host = "selfcloud";
              }
              {
                targets = [ "woxQAQ.lan:9100" ];
                labels.host = "woxQAQ";
              }
            ];
          }
        ]
      )
      "hub: scrape targets must render into vmagent's scrape config with host labels";
    assert lib.assertMsg (
      sources.Prometheus.url == "http://127.0.0.1:8428"
      && sources.victoriametrics.url == "http://127.0.0.1:8428"
      && sources.victorialogs.url == "http://127.0.0.1:9428"
      && sources.victoriatraces-metrics.url == "http://127.0.0.1:10428/select/tempo"
      && sources.victoriatraces-metrics.uid == "victoriatraces-metrics"
      && sources.victoriatraces.url == "http://127.0.0.1:10428/select/jaeger"
      && sources.victoriatraces.uid == "victoriatraces"
      && sources.infinity-dataviewer.type == "yesoreyeram-infinity-datasource"
    ) "hub: Grafana datasources must query the local VictoriaMetrics family";
    assert lib.assertMsg (lib.all (
      ds:
      lib.elem hub.pkgs.grafanaPlugins.${ds.type}
        hubConfig.services.grafana.declarativePlugins
    ) (datasources hubConfig)) "hub: every provisioned datasource needs its plugin";
    assert lib.assertMsg (
      hubConfig.services.grafana.provision.dashboards.settings == null
    ) "hub: dashboards are managed interactively, not provisioned";
    assert lib.assertMsg (
      lib.sort builtins.lessThan hubConfig.networking.firewall.allowedTCPPorts == [
        3000
        8428
        9428
        10428
      ]
    ) "hub: openFirewall must open exactly the hub ports";
    assert lib.assertMsg (
      !(hubConfig.systemd.services.victoriametrics.serviceConfig ? BindPaths)
    ) "hub: without dataDir no bind mounts may be configured";
    assert lib.assertMsg (
      hubConfig.services.grafana.dataDir == "/var/lib/grafana"
    ) "hub: without dataDir Grafana keeps its upstream state dir";
    true;

  relocatedStorage =
    assert lib.assertMsg (
      storageConfig.services.grafana.dataDir == "/data/apps/grafana"
    ) "relocatedStorage: Grafana must follow dataDir";
    assert lib.assertMsg
      (
        storageConfig.systemd.services.victoriametrics.serviceConfig.BindPaths
        == [ "/data/apps/victoriametrics:/var/lib/victoriametrics:rbind" ]
        &&
          storageConfig.systemd.services.victorialogs.serviceConfig.BindPaths
          == [ "/data/apps/victorialogs:/var/lib/victorialogs:rbind" ]
        &&
          storageConfig.systemd.services.victoriatraces.serviceConfig.BindPaths
          == [ "/data/apps/victoriatraces:/var/lib/victoriatraces:rbind" ]
      )
      "relocatedStorage: the VictoriaMetrics family must bind-mount relocated storage onto its StateDirectory";
    assert lib.assertMsg
      (
        lib.all
          (
            rule:
            lib.hasInfix "0770 root victoriametrics-" rule
            || lib.hasInfix "0770 root victoriametrics-data" rule
          )
          (
            lib.filter (
              rule: lib.hasPrefix "d /data/apps/" rule
            ) storageConfig.systemd.tmpfiles.rules
          )
        &&
          builtins.length (
            lib.filter (
              rule: lib.hasPrefix "d /data/apps/" rule
            ) storageConfig.systemd.tmpfiles.rules
          ) == 3
      )
      "relocatedStorage: tmpfiles must create one group-owned directory per service";
    true;

  deployedCollectors =
    assert lib.assertMsg
      (
        flake.nixosConfigurations.woxQAQ.config.modules.services.otelcol.endpoints
        == monitoring.endpoints deployedPorts "selfcloud.lan"
        &&
          flake.darwinConfigurations.woxMac.config.modules.services.otelcol.endpoints
          == monitoring.endpoints deployedPorts "selfcloud.local"
      )
      "collectors: OTLP endpoints must follow selfcloud listeners and use local DNS policy";
    true;

  portConsistency =
    assert lib.assertMsg
      (
        customConfig.services.victoriametrics.listenAddress == "0.0.0.0:18428"
        &&
          customConfig.services.vmagent.remoteWrite.url
          == "http://127.0.0.1:18428/api/v1/write"
        && (byName customConfig).victoriametrics.url == "http://127.0.0.1:18428"
        && (byName customConfig).Prometheus.url == "http://127.0.0.1:18428"
        &&
          monitoring.endpoints customConfig.modules.services.monitoring.ports "hub" == {
            metrics = "http://hub:18428/opentelemetry/v1/metrics";
            logs = "http://hub:9428/insert/opentelemetry/v1/logs";
            traces = "http://hub:10428/insert/opentelemetry/v1/traces";
          }
      )
      "portConsistency: overriding a port must propagate to listeners, vmagent and Grafana datasources";
    true;
}
