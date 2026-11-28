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

  actual = {
    # Host wiring: the service module is on, its environment is set up, and
    # the timezone follows the proxy exit region instead of the locale
    # default.
    computerUseEnable = config.modules.services.computerUse.enable;
    linger = config.users.users.woxQAQ.linger;
    atspi = config.services.gnome.at-spi2-core.enable;
    dconf = config.programs.dconf.enable;
    graphics = config.hardware.graphics.enable;
    timeZone = config.time.timeZone;

    # The home session: all user services exist with restart-on-failure, and
    # the VNC server stays loopback-only.
    userServices = builtins.map (
      name: home.systemd.user.services ? ${name}
    ) userServices;
    servicesRestartAlways = builtins.map (
      name: home.systemd.user.services.${name}.Service.Restart == "always"
    ) userServices;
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
    userServices = map (_: true) userServices;
    servicesRestartAlways = map (_: true) userServices;
    vncLocalhostOnly = true;
    browserFlagsClean = true;
  };
in
assert lib.assertMsg (actual == wanted)
  "computer-use: expected ${builtins.toJSON wanted}, got ${builtins.toJSON actual}";
# Force Home Manager's generated files and assertions for the full configuration.
assert builtins.isString home.home.activationPackage.drvPath;
true
