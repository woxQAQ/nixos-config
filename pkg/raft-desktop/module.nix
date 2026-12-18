{
  config,
  lib,
  osConfig ? null,
  pkgs,
  ...
}:
let
  hasRaft = builtins.any (pkg: (pkg.pname or "") == "raft-desktop") (
    config.home.packages
    ++ (
      if osConfig != null then osConfig.environment.systemPackages or [ ] else [ ]
    )
  );
  raftBinDir = "${config.xdg.dataHome}/raft-desktop/bin";
in
lib.mkIf hasRaft {
  # Stable out-of-PATH shim directory so a long-running raft-computer daemon
  # keeps resolving a valid Pi binary across Home Manager switches and GC.
  xdg.dataFile."raft-desktop/bin/pi".source = "${pkgs.raft-desktop.pi}/bin/pi";

  # raft-computer __service captures its runtime PATH on both NixOS and macOS
  # by spawning `$SHELL -i -l -c "exec '<.../raft-computer>' __print-env ..."`.
  # Prepend the fd-3 shim directory only for that probe so interactive shells,
  # T3 Code, and other tools keep using the unmodified Pi binary.
  programs.zsh.initContent = lib.mkAfter ''
    case "''${ZSH_EXECUTION_STRING:-}" in
      *raft-computer*__print-env*)
        export PATH="${raftBinDir}:$PATH"
        ;;
    esac
  '';

  programs.bash.bashrcExtra = lib.mkAfter ''
    case "''${BASH_EXECUTION_STRING:-}" in
      *raft-computer*__print-env*)
        export PATH="${raftBinDir}:$PATH"
        ;;
    esac
  '';
}
