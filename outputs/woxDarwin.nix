{
  mylib,
  inputs,
  system,
  ...
}@args:
let
  name = "woxMac";
  darwin-modules = [
    inputs.agenix.darwinModules.default
    ../hosts/${name}
    ../modules/${system}
    ../modules/public
    ../secrets/darwin.nix
    {
      modules.flclash.enable = true;
      modules.darwin = {
        rime.enable = true;
        camera-push.enable = true;
        brew.casks = [
          # keep-sorted start
          "feishu"
          "google-chrome"
          # nixpkgs pins koodo-reader to electron_41, which is marked EOL/insecure;
          # the cask ships the upstream-signed binary instead
          # "koodo-reader"
          # a gba emulators to play gba games
          "mgba-app"
          # Open broadcast studio
          "obs"
          "pixpin"
          "raycast"
          # keep-sorted end
        ];
      };
    }
  ];
  home-modules = [
    ../home/darwin
  ]
  ++ [
    ../home/agents
    inputs.hidpipe.homeManagerModules.default
    (
      { fastest-pkg, ... }:
      {
        # macOS 注入端。woxqaq.local 由 Linux 侧 avahi 发布。
        # 固定安装并签名 ~/Applications 中的两个 agent；首次迁移需授权一次。
        launchd.agents.hidpipe.config.EnvironmentVariables.OTEL_EXPORTER_OTLP_LOGS_ENDPOINT =
          "http://selfcloud.local:9428/insert/opentelemetry/v1/logs";
        services.hidpipe = {
          enable = true;
          localSigning.enable = true;
          host = "woxqaq.local";
          latencyStats = true;
          trace.endpoint = "http://selfcloud.local:10428/insert/opentelemetry/v1/traces";
          inputFeedback = true;
          clipboard = {
            enable = true;
          };
          openlogi = {
            enable = true;
            gui.enable = true;
            basePackage = fastest-pkg.openlogi;
          };
        };
      }
    )
    {
      modules.agents = {
        profile = "terminal";
      };
    }
    ../home/public/profiles/workstation.nix
    {
      modules.public = {
        cloud-native.enable = true;
        zed.enable = true;
        neovim.enable = true;
        helix.enable = true;
        playwright.enable = true;
        terminal = {
          emulators = [
            "ghostty"
          ];
          font-size = 15;
          font-family = "IoskeleyMonoTerm Nerd Font Mono";
          # Yozai(悠哉字体) 的手写圆润字形作为 CJK fallback
          # font-family-fallbacks = [ "Yozai" ];
        };
      };
    }
  ];
  modules_ = {
    inherit darwin-modules home-modules;
    username = "woxqaq";
    hostname = name;
  };
in
{
  darwinConfigurations = {
    "${name}" = mylib.mkDarwin (args // modules_);
  };
}
