# Eval assertions for the cua-vm computer-use configuration. Run with:
# nix eval --impure --offline --no-update-lock-file --json --expr \
#   'import ./tests/computer-use.nix { flake = builtins.getFlake (toString ./.); }'
{
  flake,
}:
let
  inherit (flake.inputs.nixpkgs) lib;
  config = flake.nixosConfigurations.cua-vm.config;
  home = config.home-manager.users.woxQAQ;

  userServices = [
    "xvfb"
    "i3"
    "autocutsel-primary"
    "autocutsel-clipboard"
    "x11vnc"
  ];

  # The invariant that keeps the guest looking like a real user device: the
  # browser command line carries no automation/CDP switch. Adding any of
  # these flags is a design regression, not a tuning change —
  # `--remote-debugging-port` is a persistent, page-detectable endpoint, and
  # the other two flip `navigator.webdriver` / mark the setup as automated.
  forbiddenBrowserFlagPrefixes = [
    "--remote-debugging-port"
    "--enable-automation"
    "--disable-blink-features=AutomationControlled"
  ];

  browserFlags = home.programs.brave.commandLineArgs;
  browserFlagsClean =
    (
      !builtins.any (
        flag:
        builtins.any (
          prefix: builtins.match "${prefix}.*" flag != null
        ) forbiddenBrowserFlagPrefixes
      ) browserFlags
    )
    && builtins.elem "--force-webrtc-ip-handling-policy=disable_non_proxied_udp" browserFlags
    && builtins.elem "--force-renderer-accessibility" browserFlags;

  noChinaTimeServers =
    !builtins.any (
      server: builtins.match ".*(aliyun|tencent).*" server != null
    ) config.networking.timeServers;

  sshForwardLoopback = builtins.any (
    fwd:
    fwd.from == "host"
    && fwd.proto == "tcp"
    && fwd.host.address == "127.0.0.1"
    && fwd.host.port == 2222
    && fwd.guest.port == 22
  ) config.virtualisation.forwardPorts;

  actual = {
    # Host wiring: the service module is on, its environment is set up, and
    # timezone/locale/NTP align with the proxy exit region without China leaks.
    computerUseEnable = config.modules.services.computerUse.enable;
    linger = config.users.users.woxQAQ.linger;
    atspi = config.services.gnome.at-spi2-core.enable;
    dconf = config.programs.dconf.enable;
    graphics = config.hardware.graphics.enable;
    timeZone = config.time.timeZone;
    defaultLocale = config.i18n.defaultLocale;
    extraLocaleSettings = config.i18n.extraLocaleSettings;
    inherit noChinaTimeServers;

    # Cattle VM wiring: headless QEMU VM with loopback-only SSH forward, no
    # duplicate authorized keys, minimal firewall, and no dotfiles checkout hook.
    vmGraphics = config.virtualisation.graphics;
    inherit sshForwardLoopback;
    authorizedKeysCount = builtins.length config.users.users.woxQAQ.openssh.authorizedKeys.keys;
    allowedTCPPorts = config.networking.firewall.allowedTCPPorts;
    hasMutableConfigCheck = home.home.activation ? checkMutableConfig;

    # The home session: all user services exist with restart-on-failure, Xvfb
    # waits until ready, and the VNC server stays loopback-only.
    userServices = builtins.map (
      name: home.systemd.user.services ? ${name}
    ) userServices;
    servicesRestartAlways = builtins.map (
      name: home.systemd.user.services.${name}.Service.Restart == "always"
    ) userServices;
    xvfbHasReadyCheck = home.systemd.user.services.xvfb.Service ? ExecStartPost;
    # ExecStart is a list in the module system; join it before matching.
    vncLocalhostOnly =
      builtins.match ".*-localhost.*" (
        builtins.concatStringsSep " " home.systemd.user.services.x11vnc.Service.ExecStart
      ) != null;
    inherit browserFlagsClean;
  };

  wanted = {
    computerUseEnable = true;
    linger = true;
    atspi = true;
    dconf = true;
    graphics = true;
    timeZone = "America/Los_Angeles";
    defaultLocale = "en_US.UTF-8";
    extraLocaleSettings = { };
    noChinaTimeServers = true;
    vmGraphics = false;
    sshForwardLoopback = true;
    authorizedKeysCount = 3;
    allowedTCPPorts = [ 22 ];
    hasMutableConfigCheck = false;
    userServices = map (_: true) userServices;
    servicesRestartAlways = map (_: true) userServices;
    xvfbHasReadyCheck = true;
    vncLocalhostOnly = true;
    browserFlagsClean = true;
  };
in
assert lib.assertMsg (actual == wanted)
  "computer-use: expected ${builtins.toJSON wanted}, got ${builtins.toJSON actual}";
# Force both the VM runner derivation and Home Manager's activation package.
assert builtins.isString config.system.build.vm.drvPath;
assert builtins.isString home.home.activationPackage.drvPath;
true
