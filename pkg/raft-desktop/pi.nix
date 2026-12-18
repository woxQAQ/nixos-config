{
  lib,
  nodejs,
  pi,
  runCommand,
  runtimeShell,
}:
# Post-build wrapper over llm-agents' cached Bun-compiled Pi binary, used only
# by Raft. Reusing the upstream binary avoids rebuilding Pi's npm dependency
# tree from source while repairing Bun's pre-opened fd-3 `net.Socket` handling
# whenever Raft/OAR launches a Pi RPC subprocess (`OAR_PI_RPC_DIRECTORY` set).
runCommand "raft-pi-${pi.version}"
  {
    pname = "raft-pi";
    inherit (pi) version meta;
    nativeBuildInputs = [ nodejs ];
  }
  ''
    mkdir -p "$out/bin"
    cat > "$out/bin/pi" <<'EOF'
    #!${runtimeShell}
    if [ -n "''${OAR_PI_RPC_DIRECTORY:-}" ]; then
      if [ "''${BUN_OPTIONS+set}" = set ]; then
        export RAFT_PI_PREV_BUN_OPTIONS="$BUN_OPTIONS"
        export BUN_OPTIONS="$BUN_OPTIONS --preload=${./oar-fd3-preload.mjs}"
      else
        unset RAFT_PI_PREV_BUN_OPTIONS
        export BUN_OPTIONS="--preload=${./oar-fd3-preload.mjs}"
      fi
    fi
    exec ${lib.getExe pi} "$@"
    EOF
    chmod +x "$out/bin/pi"

    HOME="$(mktemp -d)" node ${./check-rpc-fd3.mjs} "$out/bin/pi"
  ''
