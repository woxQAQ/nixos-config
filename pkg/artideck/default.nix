{
  lib,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  bash,
  jq,
  makeShellWrapper,
  nodejs,
}:
let
  inherit (stdenvNoCC.hostPlatform) system;
  version = "2.3.29";

  platforms = {
    x86_64-linux = {
      target = "linux-x64";
      daemonHash = "sha256-Mdalk8fNYiRLNb7V3f44C3w1KcSW+oyJFpH286LYepg=";
      hookHash = "sha256-gBTNpY/ZixjhfTIluMxCdXgoYD74JCw1SehVyXMDEqc=";
    };
    aarch64-linux = {
      target = "linux-arm64";
      daemonHash = "sha256-fOlWes+tXROYeY53IchLeYshfJDXklO+uDm7Vooh1Xc=";
      hookHash = "sha256-9uTT9dnZKQwQuDeUm6A91ENeXg+FI08LEIcL/M6994s=";
    };
    aarch64-darwin = {
      target = "darwin-arm64";
      daemonHash = "sha256-SLzvIWqlmOFMJNYfT22uSfmdIZc7LnmDugGSqgk2DuM=";
      hookHash = "sha256-H00suWSVS8m0BjgJIw2f9VOlk6aV+d1QamJcovIFPbU=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");

  npmSrc = fetchurl {
    url = "https://registry.npmjs.org/artideck/-/artideck-${version}.tgz";
    hash = "sha256-FlbufLLQDYiVAm8fcqQ8oWNyYlvMJCGtq6UzJD38Q1Y=";
  };

  pluginSrc = fetchFromGitHub {
    owner = "Innei";
    repo = "artideck";
    rev = "v${version}";
    hash = "sha256-lBHCh6xVmzhdfQSVYfKsu0bTrhVqBfjwc5p+DOfqxRQ=";
  };

  daemonBin = fetchurl {
    url = "https://github.com/Innei/artideck/releases/download/v${version}/adeck-daemon-${platform.target}";
    hash = platform.daemonHash;
  };

  hookBin = fetchurl {
    url = "https://github.com/Innei/artideck/releases/download/v${version}/adeck-hook-${platform.target}";
    hash = platform.hookHash;
  };

  skillNames = {
    artifacts = [
      "artifacts"
      "interface-craft"
    ];
    full = [
      "artifacts"
      "brainstorming"
      "design-system"
      "executing-specs"
      "interface-craft"
      "product-structure"
      "route"
      "using-git-worktrees"
      "verifying"
    ];
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "artideck";
  inherit version;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # Prebuilt Linux binaries are static-pie ELF; macOS binaries keep upstream signatures.
  dontStrip = true;
  dontFixup = true;

  nativeBuildInputs = [
    jq
    makeShellWrapper
  ];

  installPhase = ''
        runHook preInstall

        # 1. Unpack npm runtime (CLI, viewer, runtime, browser extension) and install
        #    pinned Rust binaries alongside it so neither the CLI nor any hook ever
        #    attempts an imperative runtime download.
        appDir="$out/libexec/artideck"
        mkdir -p "$appDir" "$appDir/bin" "$out/bin" "$out/share/artideck"
        tar -xzf "${npmSrc}" -C "$appDir" --strip-components=1

        install -Dm755 "${daemonBin}" "$appDir/dist/adeck-daemon"
        install -Dm755 "${hookBin}" "$appDir/bin/adeck-hook"

        ln -s ../libexec/artideck/dist/adeck-daemon "$out/bin/adeck-daemon"
        ln -s ../libexec/artideck/bin/adeck-hook "$out/bin/adeck-hook"
        ln -s ../../libexec/artideck/dist/extension "$out/share/artideck/extension"

        for cmd in adeck artideck ryugi ryugi-artifacts; do
          makeShellWrapper "${nodejs}/bin/node" "$out/bin/$cmd" \
            --add-flags "$appDir/bin/ryugi.cjs" \
            --set-default RYUGI_DAEMON_BIN "$appDir/dist/adeck-daemon" \
            --set-default RYUGI_HOOK_BIN "$appDir/bin/adeck-hook" \
            --set-default RYUGI_NO_UPDATE_CHECK "1"
        done

        # 2. Prepare a patched staging copy of the upstream plugin tree.
        stage="$TMPDIR/plugin-stage"
        mkdir -p "$stage"
        cp -r "${pluginSrc}/." "$stage/"
        chmod -R u+w "$stage"

        # Route the skill launcher directly to our packaged CLI and binaries with
        # matching release version so the standalone CLI and skill invocations share
        # one daemon without npm lookups or version-mismatch restarts.
        substituteInPlace "$stage/skills/artifacts/app/ryugi.cjs" \
          --replace-fail \
            "const local = path.join(__dirname, 'cli.cjs');" \
            "const local = '$appDir/dist/cli.cjs';" \
          --replace-fail \
            "    ...process.env," \
            "    RYUGI_DAEMON_BIN: '$appDir/dist/adeck-daemon',
        RYUGI_HOOK_BIN: '$appDir/bin/adeck-hook',
        RYUGI_NO_UPDATE_CHECK: '1',
        ...process.env," \
          --replace-fail \
            "env.RYUGI_ARTIFACTS_VERSION = localVersion();" \
            "env.RYUGI_ARTIFACTS_VERSION = '${version}';" \
          --replace-fail \
            "  const version = pluginVersion();" \
            "  const packaged = resolveHookCandidate('$appDir/bin/adeck-hook');
      if (packaged) return packaged;
      const version = pluginVersion();"

        substituteInPlace "$stage/skills/artifacts/app/hook-bin.sh" \
          --replace-fail \
            '  version="$(ryugi_plugin_version "$1")" || return 1' \
            "  if [ -f \"$appDir/bin/adeck-hook\" ] && [ -x \"$appDir/bin/adeck-hook\" ]; then printf '%s\n' \"$appDir/bin/adeck-hook\"; return 0; fi
      version=\"\$(ryugi_plugin_version \"\$1\")\" || return 1"

        # Keep hook dispatch functional even when harnesses spawn hooks with a minimal PATH.
        substituteInPlace "$stage/hooks/run-hook.cmd" \
          --replace-fail \
            'elif command -v bash >/dev/null 2>&1; then' \
            'elif [ -x "${bash}/bin/bash" ]; then
      shell="${bash}/bin/bash"
    elif command -v bash >/dev/null 2>&1; then'

        for script in \
          "$stage/hooks/after-tool" \
          "$stage/hooks/agent-event" \
          "$stage/hooks/session-start" \
          "$stage/hooks/stop" \
          "$stage/hooks/user-prompt-submit" \
          "$stage/hooks/watch-comments" \
          "$stage/skills/artifacts/app/codex-hook"; do
          substituteInPlace "$script" \
            --replace-fail '#!/usr/bin/env bash' '#!${bash}/bin/bash'
          chmod +x "$script"
        done

        for nodeScript in \
          "$stage/skills/artifacts/app/adeck.cjs" \
          "$stage/skills/artifacts/app/ryugi.cjs" \
          "$stage/skills/artifacts/app/ryugi-artifacts.cjs"; do
          substituteInPlace "$nodeScript" \
            --replace-fail '#!/usr/bin/env node' '#!${nodejs}/bin/node'
          chmod +x "$nodeScript"
        done

        # Strip dev-only metadata from package.json, matching upstream `adeck install`.
        jq 'del(.scripts, .devDependencies, ."simple-git-hooks", ."lint-staged")' \
          "$stage/package.json" > "$stage/package.json.clean"
        mv "$stage/package.json.clean" "$stage/package.json"

        # Point Antigravity's auxiliary-pane sidecar at the packaged Node runtime.
        jq --arg node "${nodejs}/bin/node" '.command = $node' \
          "$stage/sidecars/artifacts/sidecar.json" > "$stage/sidecars/artifacts/sidecar.json.tmp"
        mv "$stage/sidecars/artifacts/sidecar.json.tmp" "$stage/sidecars/artifacts/sidecar.json"

        # 3. Export mode-filtered skills trees for harnesses that consume flat skills.
        mkdir -p "$out/share/artideck/skills/artifacts" "$out/share/artideck/skills/full"
        for skill in ${lib.escapeShellArgs skillNames.artifacts}; do
          cp -r "$stage/skills/$skill" "$out/share/artideck/skills/artifacts/$skill"
        done
        for skill in ${lib.escapeShellArgs skillNames.full}; do
          cp -r "$stage/skills/$skill" "$out/share/artideck/skills/full/$skill"
        done

        # 4. Stage per-harness plugin bundles for both `artifacts` and `full` modes.
        for mode in artifacts full; do
          # Claude Code plugin (~/.claude/skills/{adeck-lite,adeck})
          claudeDir="$out/share/artideck/plugins/$mode/claude"
          mkdir -p "$claudeDir/hook/target/release"
          cp -r "$stage/.claude-plugin" "$stage/hooks" "$stage/monitors" "$stage/package.json" "$claudeDir/"
          cp -r "$out/share/artideck/skills/$mode" "$claudeDir/skills"
          rm -f "$claudeDir/hooks/hooks-antigravity.json" "$claudeDir/hooks/hooks-cursor.json"
          claudePluginName="adeck"
          if [ "$mode" = "artifacts" ]; then
            claudePluginName="adeck-lite"
          fi
          jq --arg name "$claudePluginName" '.name = $name' \
            "$claudeDir/.claude-plugin/plugin.json" > "$claudeDir/.claude-plugin/plugin.json.tmp"
          mv "$claudeDir/.claude-plugin/plugin.json.tmp" "$claudeDir/.claude-plugin/plugin.json"
          ln -s "$appDir/bin/adeck-hook" "$claudeDir/hook/target/release/adeck-hook"

          # Antigravity plugin (~/.gemini/config/plugins/adeck)
          agyDir="$out/share/artideck/plugins/$mode/antigravity"
          mkdir -p "$agyDir/hook/target/release"
          cp -r "$stage/.antigravity-plugin" "$stage/assets" "$stage/hooks" "$stage/sidecars" "$stage/package.json" "$agyDir/"
          cp -r "$out/share/artideck/skills/$mode" "$agyDir/skills"
          cp "$agyDir/hooks/hooks-antigravity.json" "$agyDir/hooks.json"
          rm -f "$agyDir/hooks/hooks.json" "$agyDir/hooks/hooks-cursor.json" "$agyDir/hooks/hooks-antigravity.json"
          ln -s "$appDir/bin/adeck-hook" "$agyDir/hook/target/release/adeck-hook"

          # Pi extension bundle (~/.pi/agent/extensions/artideck)
          # Skills are mounted separately under ~/.pi/agent/skills/ so we omit
          # `pi.skills` from package.json and keep only app helpers (+ route in full mode).
          piDir="$out/share/artideck/plugins/$mode/pi"
          mkdir -p "$piDir/skills/artifacts" "$piDir/hook/target/release"
          cp -r "$stage/.pi" "$piDir/"
          cp -r "$stage/skills/artifacts/app" "$piDir/skills/artifacts/app"
          if [ "$mode" = "full" ]; then
            mkdir -p "$piDir/skills/route"
            cp "$stage/skills/route/SKILL.md" "$piDir/skills/route/SKILL.md"
          fi
          jq 'del(.pi.skills, .omp)' "$stage/package.json" > "$piDir/package.json"
          ln -s "$appDir/bin/adeck-hook" "$piDir/hook/target/release/adeck-hook"
        done

        install -Dm444 "${pluginSrc}/LICENSE" "$out/share/licenses/artideck/LICENSE-plugin-MIT"
        install -Dm444 "$appDir/LICENSE" "$out/share/licenses/artideck/LICENSE-app"

        runHook postInstall
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ jq ];
  installCheckPhase = ''
    runHook preInstallCheck

    export HOME="$TMPDIR/check-home"
    mkdir -p "$HOME"

    # CLI reports exact pinned version and required output protocol without network.
    cliVersion="$("$out/bin/adeck" --version --format json)"
    printf '%s\n' "$cliVersion" | jq -e --arg v "${version}" '
      .schema == "ryugi.cli/v1"
      and .outcome == "success"
      and .data.version == $v
      and (.data.capabilities | index("reviewBundlesV1") != null)
    ' > /dev/null

    # Bundled Rust binaries execute cleanly.
    "$out/bin/adeck-daemon" --version | grep -Fq "adeck-daemon ${version}"
    "$out/bin/adeck-hook" --version > /dev/null

    # Skill launcher resolves the packaged CLI completely offline (no npm on PATH).
    launcherVersion="$(PATH="${nodejs}/bin" "${nodejs}/bin/node" \
      "$out/share/artideck/skills/artifacts/artifacts/app/adeck.cjs" \
      --version --format json)"
    printf '%s\n' "$launcherVersion" | jq -e --arg v "${version}" '
      .schema == "ryugi.cli/v1"
      and .outcome == "success"
      and .data.version == $v
    ' > /dev/null

    # Browser extension manifest is present and matches package version.
    jq -e --arg v "${version}" '.version == $v' \
      "$out/share/artideck/extension/manifest.json" > /dev/null

    # Verify all staged harness plugin layouts for both modes.
    for mode in artifacts full; do
      claudeDir="$out/share/artideck/plugins/$mode/claude"
      agyDir="$out/share/artideck/plugins/$mode/antigravity"
      piDir="$out/share/artideck/plugins/$mode/pi"

      test -f "$claudeDir/.claude-plugin/plugin.json"
      test -f "$claudeDir/hooks/hooks.json"
      test -f "$claudeDir/monitors/monitors.json"
      test -x "$claudeDir/hook/target/release/adeck-hook"

      test -f "$agyDir/.antigravity-plugin/plugin.json"
      test -f "$agyDir/hooks.json"
      test ! -e "$agyDir/hooks/hooks.json"
      test -f "$agyDir/sidecars/artifacts/sidecar.json"
      test -x "$agyDir/hook/target/release/adeck-hook"

      test -f "$piDir/package.json"
      test -f "$piDir/.pi/extensions/ryugi.ts"
      test -x "$piDir/hook/target/release/adeck-hook"
      jq -e '.pi.extensions == ["./.pi/extensions/ryugi.ts"] and (.pi.skills == null)' \
        "$piDir/package.json" > /dev/null
    done

    test ! -e "$out/share/artideck/skills/artifacts/route"
    test -f "$out/share/artideck/skills/full/route/SKILL.md"
    test ! -e "$out/share/artideck/plugins/artifacts/pi/skills/route"
    test -f "$out/share/artideck/plugins/full/pi/skills/route/SKILL.md"

    runHook postInstallCheck
  '';

  passthru = {
    inherit skillNames;
  };

  meta = {
    description = "Interactive artifacts workbench, CLI, browser extension, and coding-agent integrations";
    homepage = "https://artideck.dev";
    changelog = "https://github.com/Innei/artideck/releases/tag/v${finalAttrs.version}";
    license = [
      lib.licenses.mit
      lib.licenses.unfree
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "adeck";
  };
})
