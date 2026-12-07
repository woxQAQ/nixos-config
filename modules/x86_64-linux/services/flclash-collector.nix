{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.services.flclashCollector;

  args = [
    "--otlp-endpoint"
    cfg.otlpEndpoint
    "--host-name"
    cfg.hostName
    "--flush-interval"
    (toString cfg.flushInterval)
    "--checkpoint-interval"
    (toString cfg.checkpointInterval)
    "--min-log-bytes"
    (toString cfg.minLogBytes)
  ]
  ++ lib.optionals (cfg.configFile != null) [
    "--config-file"
    cfg.configFile
  ]
  ++ lib.optionals (cfg.controller != null) [
    "--controller"
    cfg.controller
  ]
  ++ lib.optionals (cfg.secretFile != null) [
    "--secret-file"
    (toString cfg.secretFile)
  ];
in
{
  options.modules.services.flclashCollector = {
    enable = lib.mkEnableOption ''
      FlClash / Mihomo connection telemetry collector exporting DELTA metrics
      and per-connection logs via OTLP/HTTP
    '';

    package = lib.mkPackageOption pkgs "flclash-collector" { };

    user = lib.mkOption {
      type = lib.types.str;
      example = "alice";
      description = ''
        User running FlClash. The collector runs as this user so it can read
        FlClash's generated config.yaml without elevated privileges.
      '';
    };

    configFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/home/${cfg.user}/.local/share/com.follow.clash/config.yaml";
      description = ''
        Path to FlClash's generated config.yaml used to auto-discover
        `external-controller` and `secret`. Set to `null` when specifying
        {option}`controller` explicitly without a FlClash config file.
      '';
    };

    controller = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "127.0.0.1:9090";
      description = ''
        Optional explicit Mihomo external-controller address overriding
        {option}`configFile`.
      '';
    };

    secretFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Optional path to a file containing the Mihomo external-controller
        secret. When unset, the secret is read from {option}`configFile`.
      '';
    };

    otlpEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "http://127.0.0.1:4318";
      description = ''
        Base OTLP/HTTP endpoint (typically the co-located otelcol gateway).
        Metrics are sent to `<otlpEndpoint>/v1/metrics` and connection logs to
        `<otlpEndpoint>/v1/logs`.
      '';
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      description = "Value of the OTLP `host.name` resource attribute.";
    };

    flushInterval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Seconds between OTLP metric and log flushes.";
    };

    checkpointInterval = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 300;
      description = ''
        Seconds between additive delta checkpoint logs for long-lived
        connections. Set to 0 to log only when a connection closes.
      '';
    };

    minLogBytes = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = ''
        Minimum delta bytes required before emitting a closed-connection log
        record.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.configFile != null || cfg.controller != null;
        message = ''
          modules.services.flclashCollector: at least one of configFile or
          controller must be set.
        '';
      }
    ];

    systemd.services.flclash-collector = {
      description = "FlClash / Mihomo OTLP traffic telemetry collector";
      after = [
        "network-online.target"
        "opentelemetry-collector.service"
      ];
      wants = [
        "network-online.target"
        "opentelemetry-collector.service"
      ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = config.users.users.${cfg.user}.group;
        ExecStart = "${lib.getExe cfg.package} ${lib.escapeShellArgs args}";
        Restart = "on-failure";
        RestartSec = 5;

        # The collector only reads config.yaml and speaks loopback HTTP/WS.
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectControlGroups = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        MemoryMax = "128M";
      };
    };
  };
}
