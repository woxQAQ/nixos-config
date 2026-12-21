# Integration tests for modules/x86_64-linux/services/flclash-collector.nix.
#
# Run with:
#   nix eval --impure --json --expr 'import ./tests/flclash-collector.nix { flake = builtins.getFlake (toString ./.); }'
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
          nixpkgs.overlays = builtins.attrValues (
            import ../overlays { inherit (flake) inputs; }
          );
          users.users.alice = {
            isNormalUser = true;
            group = "users";
          };
          networking.hostName = "workstation";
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

  defaultConfig = mkFixture {
    modules.services.flclashCollector = {
      enable = true;
      user = "alice";
    };
  };
  defaultUnit = defaultConfig.config.systemd.services.flclash-collector;

  explicitController = mkFixture {
    modules.services.flclashCollector = {
      enable = true;
      user = "alice";
      configFile = null;
      controller = "127.0.0.1:9090";
      otlpEndpoint = "http://127.0.0.1:14318";
      flushInterval = 30;
      checkpointInterval = 600;
    };
  };
  explicitUnit = explicitController.config.systemd.services.flclash-collector;

  noSource = mkFixture {
    modules.services.flclashCollector = {
      enable = true;
      user = "alice";
      configFile = null;
      controller = null;
    };
  };
in
{
  disabled =
    assert lib.assertMsg (
      !(disabled.config.systemd.services ? flclash-collector)
    ) "disabled: no systemd unit may be registered";
    true;

  defaultAutoDiscovery =
    assert lib.assertMsg (
      defaultUnit.serviceConfig.User == "alice"
      && defaultUnit.serviceConfig.Group == "users"
    ) "defaultAutoDiscovery: unit must run as the configured user/group";
    assert lib.assertMsg
      (lib.hasInfix "--config-file /home/alice/.local/share/com.follow.clash/shared_preferences.json" defaultUnit.serviceConfig.ExecStart)
      "defaultAutoDiscovery: ExecStart must point at FlClash preferences";
    assert lib.assertMsg
      (
        lib.hasInfix "--otlp-endpoint http://127.0.0.1:4318" defaultUnit.serviceConfig.ExecStart
        && lib.hasInfix "--host-name workstation" defaultUnit.serviceConfig.ExecStart
      )
      "defaultAutoDiscovery: ExecStart must pass loopback OTLP endpoint and hostname";
    assert lib.assertMsg
      (lib.elem "opentelemetry-collector.service" defaultUnit.after)
      "defaultAutoDiscovery: unit must order after opentelemetry-collector.service";
    assert lib.assertMsg (
      defaultUnit.serviceConfig.ProtectSystem == "strict"
      && defaultUnit.serviceConfig.NoNewPrivileges
    ) "defaultAutoDiscovery: systemd hardening flags must be set";
    true;

  explicitController =
    assert lib.assertMsg (
      !(lib.hasInfix "--config-file" explicitUnit.serviceConfig.ExecStart)
      && lib.hasInfix "--controller 127.0.0.1:9090" explicitUnit.serviceConfig.ExecStart
      && lib.hasInfix "--otlp-endpoint http://127.0.0.1:14318" explicitUnit.serviceConfig.ExecStart
      && lib.hasInfix "--flush-interval 30" explicitUnit.serviceConfig.ExecStart
      && lib.hasInfix "--checkpoint-interval 600" explicitUnit.serviceConfig.ExecStart
    ) "explicitController: explicit flags must override defaults";
    true;

  noSourceRejected =
    assert lib.assertMsg
      (
        !(builtins.tryEval (
          builtins.seq noSource.config.system.build.toplevel.drvPath true
        )).success
      )
      "noSourceRejected: enabling collector without configFile or controller must fail evaluation";
    true;
}
