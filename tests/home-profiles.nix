{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  hosts = flake.nixosConfigurations // flake.darwinConfigurations;
  defaults = {
    developer = true;
    workstation = false;
    zed = false;
    neovim = false;
    helix = false;
    playwright = false;
    cloudNative = false;
    tuios = true;
    terminal = [ ];
    fontFamily = "Ioskeley ChillRound Mono";
    fontSize = 14;
  };
  ghostty = defaults // {
    workstation = true;
    zed = true;
    neovim = true;
    helix = true;
    playwright = true;
    cloudNative = true;
    terminal = [ "ghostty" ];
    fontSize = 15;
  };
  cases = {
    selfcloud = defaults // {
      developer = false;
      tuios = false;
    };
    wsl = defaults;
    windows-vm1 = defaults // {
      workstation = true;
      terminal = [ "kitty" ];
    };
    woxQAQ = ghostty;
    woxMac = ghostty // {
      fontFamily = "IoskeleyMonoTerm Nerd Font Mono";
    };
    woxMac-m1 = ghostty // {
      neovim = false;
      playwright = false;
      cloudNative = false;
      fontFamily = "IoskeleyMonoTerm Nerd Font Mono";
    };
  };
  check =
    name: host: expected:
    let
      users = builtins.attrValues host.config.home-manager.users;
      home = builtins.head users;
      packages = map (package: package.pname or package.name) home.home.packages;
      actual = {
        go = home.programs.go.enable;
        rust = lib.elem "rustc" packages;
        node = lib.elem "nodejs" packages;
        direnv = home.programs.direnv.enable;
        dbeaver = home.programs.dbeaver.enable;
        zed = home.programs.zed-editor.enable;
        neovim = home.programs.nixvim.enable;
        helix = home.programs.helix.enable;
        playwright = home.modules.public.playwright.enable;
        cloudNative = home.modules.public.cloud-native.enable or false;
        kubectl = lib.elem "kubectl" packages;
        k9s = home.programs.k9s.enable && lib.elem "k9s" packages;
        kubecolor = home.programs.kubecolor.enable && lib.elem "kubecolor" packages;
        kubectlAlias = home.programs.zsh.shellAliases.k or null;
        tuios = home.modules.public.tuios.enable;
        ffmpeg = lib.elem "ffmpeg-full" packages;
        imagemagick = lib.elem "imagemagick" packages;
        graphviz = lib.elem "graphviz" packages;
        terminal = home.modules.public.terminal.emulators;
        kitty = home.programs.kitty.enable;
        ghostty = home.programs.ghostty.enable;
        alacritty = home.programs.alacritty.enable;
        fontFamily = home.modules.public.terminal.font-family;
        fontSize = home.modules.public.terminal.font-size;
        fontFallbacks = home.modules.public.terminal.font-family-fallbacks;
      };
      wanted = {
        inherit (expected)
          zed
          neovim
          helix
          playwright
          cloudNative
          tuios
          terminal
          fontFamily
          fontSize
          ;
        go = expected.developer;
        rust = expected.developer;
        node = expected.developer;
        direnv = expected.developer;
        kubectl = expected.cloudNative;
        k9s = expected.cloudNative;
        kubecolor = expected.cloudNative;
        kubectlAlias = if expected.cloudNative then "kubectl" else null;
        dbeaver = expected.workstation;
        ffmpeg = expected.workstation;
        imagemagick = expected.workstation;
        graphviz = expected.developer;
        kitty = lib.elem "kitty" expected.terminal;
        ghostty = lib.elem "ghostty" expected.terminal;
        alacritty = lib.elem "alacritty" expected.terminal;
        fontFallbacks = [ ];
      };
    in
    assert builtins.length users == 1;
    assert lib.assertMsg (
      actual == wanted
    ) "${name}: expected ${builtins.toJSON wanted}, got ${builtins.toJSON actual}";
    assert
      home.programs.git.enable
      && home.programs.nushell.enable
      && home.programs.yazi.enable;
    assert lib.all (package: lib.elem package packages) [
      "nixd"
      "nixfmt"
      "nh"
    ];
    assert lib.hasInfix "registry=https://registry.npmmirror.com/"
      home.home.file.".npmrc".text;
    assert lib.hasInfix "min-release-age=2" home.home.file.".npmrc".text;
    assert lib.hasInfix "minimumReleaseAge: 2880"
      home.xdg.configFile."pnpm/config.yaml".text;
    # Evaluate generated files and Home Manager assertions without activating a system.
    assert builtins.isString home.home.activationPackage.drvPath;
    true;
  developerServer = hosts.selfcloud.extendModules {
    modules = [
      {
        home-manager.users.woxQAQ.imports = [
          "${flake.outPath}/home/public/profiles/developer.nix"
        ];
      }
    ];
  };
  workstationDefaults = hosts.wsl.extendModules {
    modules = [
      {
        home-manager.users.woxQAQ.imports = [
          "${flake.outPath}/home/public/profiles/workstation.nix"
        ];
      }
    ];
  };
  workstationNoTerminal = hosts.woxQAQ.extendModules {
    modules = [
      {
        home-manager.users.woxQAQ.modules.public.terminal.emulators = lib.mkForce [ ];
      }
    ];
  };
  serverHome = builtins.head (
    builtins.attrValues hosts.selfcloud.config.home-manager.users
  );
  serverPackages = map (
    package: package.pname or package.name
  ) serverHome.home.packages;
in
lib.mapAttrs (name: expected: check name hosts.${name} expected) cases
// {
  systemEditor =
    let
      checkEditor =
        settings: installed: editor:
        let
          host = hosts.selfcloud.extendModules {
            modules = [ { modules.public.systemHelix = settings; } ];
          };
          inherit (host.config.environment) systemPackages variables;
        in
        assert (lib.elem host.pkgs.helix systemPackages) == installed;
        assert variables.EDITOR == editor && variables.VISUAL == editor;
        assert !host.config.home-manager.users.woxQAQ.programs.helix.enable;
        true;
    in
    assert checkEditor { } true "hx";
    assert checkEditor { defaultEditor = false; } true "nvim";
    assert checkEditor { enable = lib.mkForce false; } false "nvim";
    true;
  developerServer =
    assert lib.all (package: lib.elem package serverPackages) [
      "pi"
      "uv"
      "pnpm"
      "devenv"
      "ast-grep"
    ];
    assert developerServer.config.fileSystems == hosts.selfcloud.config.fileSystems;
    assert
      developerServer.config.services.gitea.settings
      == hosts.selfcloud.config.services.gitea.settings;
    check "developerServer" developerServer (
      cases.selfcloud // { developer = true; }
    );
  workstationDefaults = check "workstationDefaults" workstationDefaults (
    cases.wsl
    // {
      workstation = true;
      zed = true;
      terminal = [ "kitty" ];
    }
  );
  workstationNoTerminal = check "workstationNoTerminal" workstationNoTerminal (
    cases.woxQAQ // { terminal = [ ]; }
  );
  piExtensions =
    let
      homeOf =
        name:
        builtins.head (builtins.attrValues hosts.${name}.config.home-manager.users);
      checkPiExtensions =
        name:
        let
          home = homeOf name;
          files = home.home.file;
        in
        assert !(files ? ".pi/agent/extensions");
        assert !(files ? ".pi/agent/extensions/lib");
        assert !(files ? ".pi/agent/extensions/package.json");
        assert !(files ? ".pi/agent/extensions/pi-agy");
        assert files ? ".pi/agent/extensions/subagent.ts";
        assert home.home.activation ? migratePiExtensionsDir;
        true;
    in
    assert checkPiExtensions "woxQAQ";
    assert checkPiExtensions "woxMac";
    assert checkPiExtensions "woxMac-m1";
    assert checkPiExtensions "selfcloud";
    true;
  agentsConfig =
    let
      homeOf =
        name:
        builtins.head (builtins.attrValues hosts.${name}.config.home-manager.users);
      pkgNamesOf =
        home: map (package: package.pname or package.name) home.home.packages;
      checkAgents =
        name: expected:
        let
          home = homeOf name;
          pkgs = pkgNamesOf home;
          actual = {
            cli = home.modules.agents.cli;
            desktop = home.modules.agents.desktop;
            deltaInstructions = home.xdg.configFile ? "delta/AGENTS.md";
            hasLodyManagedRuntimes = lib.all (
              runtime: home.home.file ? ${runtime.targetRelPath}
            ) (builtins.attrValues hosts.${name}.pkgs.lody.managedRuntimes);
            hasPi = lib.elem "pi" pkgs;
            hasClaude = lib.elem "claude-code" pkgs;
            hasCodebuddy = lib.elem "codebuddy-code" pkgs;
            hasOrca = lib.elem "orca" pkgs;
          };
        in
        assert lib.assertMsg (actual == expected)
          "agentsConfig.${name}: expected ${builtins.toJSON expected}, got ${builtins.toJSON actual}";
        assert home.home.file ? ".pi/agent/APPEND_SYSTEM.md";
        assert home.home.file ? ".codex/AGENTS.md";
        true;
    in
    assert checkAgents "selfcloud" {
      cli = [ ];
      desktop = [ ];
      deltaInstructions = false;
      hasLodyManagedRuntimes = false;
      hasPi = true;
      hasClaude = false;
      hasCodebuddy = false;
      hasOrca = false;
    };
    assert checkAgents "woxMac-m1" {
      cli = [
        "antigravity-cli"
        "claude-code"
        "codebuddy-code"
        "grok"
      ];
      desktop = [ ];
      deltaInstructions = false;
      hasLodyManagedRuntimes = false;
      hasPi = true;
      hasClaude = true;
      hasCodebuddy = true;
      hasOrca = false;
    };
    assert checkAgents "woxQAQ" {
      cli = [
        "antigravity-cli"
        "claude-code"
        "grok"
      ];
      desktop = [
        "bb-desktop"
        "delta"
        "lody"
        "orca"
        "t3code"
      ];
      deltaInstructions = true;
      hasLodyManagedRuntimes = true;
      hasPi = true;
      hasClaude = true;
      hasCodebuddy = false;
      hasOrca = true;
    };
    assert checkAgents "woxMac" {
      cli = [
        "antigravity-cli"
        "claude-code"
        "grok"
      ];
      desktop = [
        "antigravity-hub"
        "bb-desktop"
        "delta"
        "orca"
        "t3code"
      ];
      deltaInstructions = false;
      hasLodyManagedRuntimes = false;
      hasPi = true;
      hasClaude = true;
      hasCodebuddy = false;
      hasOrca = true;
    };
    true;
  artideck =
    let
      homeOf =
        host: builtins.head (builtins.attrValues host.config.home-manager.users);
      pkgNamesOf =
        home: map (package: package.pname or package.name) home.home.packages;
      checkArtideck =
        name: host: expected:
        let
          home = homeOf host;
          files = home.home.file;
          pkgs = pkgNamesOf home;
          extArg = "--load-extension=${home.xdg.dataHome}/artideck/extension";
          actual = {
            hasPackage = lib.elem "artideck" pkgs;
            hasPiExt = files ? ".pi/agent/extensions/artideck";
            hasPiArtifacts = files ? ".pi/agent/skills/artifacts";
            hasPiRoute = files ? ".pi/agent/skills/route";
            hasClaudeLite = files ? ".claude/skills/adeck-lite";
            hasClaudeFull = files ? ".claude/skills/adeck";
            hasClaudeFlatArtifacts = files ? ".claude/skills/artifacts";
            hasAgyPlugin = files ? ".gemini/config/plugins/adeck";
            hasAgyFlatArtifacts = files ? ".gemini/config/skills/artifacts";
            hasGrokArtifacts = files ? ".grok/skills/artifacts";
            hasSharedArtifacts = files ? ".agents/skills/artifacts";
            hasExtensionActivation = home.home.activation ? installArtideckExtension;
            hasChromiumLoadExtension = lib.elem extArg home.programs.chromium.commandLineArgs;
          };
        in
        assert lib.assertMsg (actual == expected)
          "artideck.${name}: expected ${builtins.toJSON expected}, got ${builtins.toJSON actual}";
        true;
      woxFull = hosts.woxQAQ.extendModules {
        modules = [
          {
            home-manager.users.woxQAQ.modules.agents.artideck.mode = "full";
          }
        ];
      };
      woxDisabled = hosts.woxQAQ.extendModules {
        modules = [
          {
            home-manager.users.woxQAQ.modules.agents.artideck.enable = false;
          }
        ];
      };
    in
    assert checkArtideck "selfcloud" hosts.selfcloud {
      hasPackage = true;
      hasPiExt = true;
      hasPiArtifacts = true;
      hasPiRoute = false;
      hasClaudeLite = false;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = false;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = false;
      hasSharedArtifacts = false;
      hasExtensionActivation = false;
      hasChromiumLoadExtension = false;
    };
    assert checkArtideck "woxQAQ" hosts.woxQAQ {
      hasPackage = true;
      hasPiExt = true;
      hasPiArtifacts = true;
      hasPiRoute = false;
      hasClaudeLite = true;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = true;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = true;
      hasSharedArtifacts = true;
      hasExtensionActivation = true;
      hasChromiumLoadExtension = true;
    };
    assert checkArtideck "woxMac" hosts.woxMac {
      hasPackage = true;
      hasPiExt = true;
      hasPiArtifacts = true;
      hasPiRoute = false;
      hasClaudeLite = true;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = true;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = true;
      hasSharedArtifacts = true;
      hasExtensionActivation = true;
      hasChromiumLoadExtension = false;
    };
    assert checkArtideck "woxMac-m1" hosts.woxMac-m1 {
      hasPackage = true;
      hasPiExt = true;
      hasPiArtifacts = true;
      hasPiRoute = false;
      hasClaudeLite = true;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = true;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = true;
      hasSharedArtifacts = true;
      hasExtensionActivation = true;
      hasChromiumLoadExtension = false;
    };
    assert checkArtideck "windows-vm1" hosts.windows-vm1 {
      hasPackage = false;
      hasPiExt = false;
      hasPiArtifacts = false;
      hasPiRoute = false;
      hasClaudeLite = false;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = false;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = false;
      hasSharedArtifacts = false;
      hasExtensionActivation = false;
      hasChromiumLoadExtension = false;
    };
    assert checkArtideck "woxQAQ-full" woxFull {
      hasPackage = true;
      hasPiExt = true;
      hasPiArtifacts = true;
      hasPiRoute = true;
      hasClaudeLite = false;
      hasClaudeFull = true;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = true;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = true;
      hasSharedArtifacts = true;
      hasExtensionActivation = true;
      hasChromiumLoadExtension = true;
    };
    assert checkArtideck "woxQAQ-disabled" woxDisabled {
      hasPackage = false;
      hasPiExt = false;
      hasPiArtifacts = false;
      hasPiRoute = false;
      hasClaudeLite = false;
      hasClaudeFull = false;
      hasClaudeFlatArtifacts = false;
      hasAgyPlugin = false;
      hasAgyFlatArtifacts = false;
      hasGrokArtifacts = false;
      hasSharedArtifacts = false;
      hasExtensionActivation = false;
      hasChromiumLoadExtension = false;
    };
    true;
}
