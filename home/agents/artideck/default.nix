{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.agents;
  artCfg = cfg.artideck;
  inherit (pkgs) artideck;
  inherit (artCfg) mode;

  # Mirror home/agents/default.nix: pi is always installed on hosts importing home/agents.
  cliPackageNames = lib.unique ([ "pi" ] ++ cfg.cli);

  hasPi = lib.elem "pi" cliPackageNames;
  hasClaude = lib.elem "claude-code" cliPackageNames;
  hasAntigravity =
    lib.elem "antigravity-cli" cliPackageNames
    || lib.elem "antigravity-hub" cfg.desktop;
  hasGrok = lib.elem "grok" cliPackageNames;
  hasSharedSkillsAgent =
    lib.elem "codebuddy-code" cliPackageNames
    || lib.any (name: lib.elem name cfg.desktop) [
      "bb-desktop"
      "delta"
      "lody"
      "orca"
      "t3code"
    ];

  hasBrowser =
    pkgs.stdenv.hostPlatform.isDarwin
    || config.programs.chromium.enable
    || config.programs.google-chrome.enable;

  extensionDir = "${config.xdg.dataHome}/artideck/extension";
  claudePluginName = if mode == "full" then "adeck" else "adeck-lite";

  mkSkillEntries =
    targetDir:
    builtins.listToAttrs (
      map (name: {
        name = "${targetDir}/${name}";
        value.source = "${artideck}/share/artideck/skills/${mode}/${name}";
      }) artideck.skillNames.${mode}
    );
in
lib.mkIf artCfg.enable {
  home = {
    packages = [ artideck ];

    sessionVariables = {
      RYUGI_DAEMON_BIN = "${artideck}/libexec/artideck/dist/adeck-daemon";
      RYUGI_HOOK_BIN = "${artideck}/libexec/artideck/bin/adeck-hook";
      RYUGI_NO_UPDATE_CHECK = "1";
    };

    # Mount each harness's native Artideck integration only when that agent is enabled.
    # Claude Code and Antigravity ship skills inside their plugin bundles, so we omit
    # duplicate flat skill links in ~/.claude/skills and ~/.gemini/config/skills.
    file =
      lib.optionalAttrs hasPi (
        {
          ".pi/agent/extensions/artideck".source =
            "${artideck}/share/artideck/plugins/${mode}/pi";
        }
        // mkSkillEntries ".pi/agent/skills"
      )
      // lib.optionalAttrs hasClaude {
        ".claude/skills/${claudePluginName}".source =
          "${artideck}/share/artideck/plugins/${mode}/claude";
      }
      // lib.optionalAttrs hasAntigravity {
        ".gemini/config/plugins/adeck".source =
          "${artideck}/share/artideck/plugins/${mode}/antigravity";
      }
      // lib.optionalAttrs hasGrok (mkSkillEntries ".grok/skills")
      // lib.optionalAttrs hasSharedSkillsAgent (mkSkillEntries ".agents/skills");

    # Remove legacy imperative shims from `npx artideck install` that would shadow
    # our Nix-managed `adeck`/`ryugi` binaries on PATH.
    activation.cleanupLegacyArtideckShims =
      lib.hm.dag.entryAfter [ "writeBoundary" ]
        ''
          for shim in "$HOME/.local/bin/adeck" "$HOME/.local/bin/ryugi"; do
            if [ -L "$shim" ] && [ "$(readlink "$shim")" = "$HOME/.local/share/ryugi/install/launcher.cjs" ]; then
              run rm -f "$shim"
            fi
          done
        '';

    # Sync and pair the unpacked browser extension into a writable XDG data dir.
    # Chrome/Chromium read pairing.json directly from inside the extension folder,
    # so the bundle cannot be a read-only /nix/store symlink.
    activation.installArtideckExtension = lib.mkIf hasBrowser (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        extDir="${extensionDir}"
        if [ -d "$extDir" ]; then
          run chmod -R u+w "$extDir"
        fi
        run env \
          XDG_CONFIG_HOME="${config.xdg.configHome}" \
          XDG_DATA_HOME="${config.xdg.dataHome}" \
          XDG_STATE_HOME="${config.xdg.stateHome}" \
          ARTIDECK_EXTENSION_DIR="$extDir" \
          ARTIDECK_TELEMETRY=0 \
          "${artideck}/bin/adeck" extension install --no-open --format quiet > /dev/null
        # Store copies arrive read-only (0444/0555); make them user-writable so
        # subsequent upgrades and hub refreshes can replace files cleanly.
        if [ -d "$extDir" ]; then
          run chmod -R u+w "$extDir"
        fi
      ''
    );
  };

  # Chromium supports auto-loading the unpacked extension via --load-extension.
  # Branded Google Chrome (>=137) removed --load-extension, so Chrome users load
  # `${extensionDir}` once via chrome://extensions -> Developer mode -> Load unpacked.
  programs.chromium.commandLineArgs = lib.mkIf config.programs.chromium.enable [
    "--load-extension=${extensionDir}"
  ];
}
