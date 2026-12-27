{ inputs, ... }:
let
  mkGithubMirror = import ../lib/github-mirror.nix;
  mkNixpkgs =
    nixpkgs: system:
    import nixpkgs {
      inherit system;
      config.allowUnfree = true;
    };
in
{
  package-sets = _final: prev: {
    fast = mkNixpkgs inputs.nixpkgs-fast prev.stdenv.hostPlatform.system;
    stable = mkNixpkgs inputs.nixpkgs-stable prev.stdenv.hostPlatform.system;
    unstable = mkNixpkgs inputs.nixpkgs-unstable prev.stdenv.hostPlatform.system;
  };

  modifications =
    final: prev:
    let
      inherit (mkGithubMirror final) callPackage;
    in
    {
      helix =
        inputs.helix.packages.${prev.stdenv.hostPlatform.system}.default.override
          {
            # The pinned Cylc grammar repository is no longer publicly available.
            includeGrammarIf = grammar: grammar.name != "cylc";
            grammarOverlays = [
              (_final: grammars: {
                perl = grammars.perl.overrideAttrs (old: {
                  # glibc 2.44 defines bsearch as a C23 macro; keep the scanner's
                  # bundled implementation private to avoid the libc name collision.
                  postPatch = (old.postPatch or "") + ''
                    substituteInPlace src/bsearch.c \
                      --replace-fail 'void *bsearch(' 'static void *tsp_bsearch('
                    substituteInPlace src/tsp_unicode.h \
                      --replace-fail 'return bsearch(' 'return tsp_bsearch('
                  '';
                });
              })
            ];
          };

      # Home Manager still references deprecated xorg aliases.
      xorg = prev.xorg // {
        inherit (prev) lndir;
        inherit (prev) xrdb;
      };

      # In-tree packages from pkg/, exposed as pkgs.<name>.
      agent-skills = callPackage ../pkg/agent-skills { };
      altserver-linux = callPackage ../pkg/altserver-linux { };
      bb-desktop = callPackage ../pkg/bb-desktop { };
      chillroundf = callPackage ../pkg/chillroundf { };
      codiff = callPackage ../pkg/codiff { };
      computer-use-linux = callPackage ../pkg/computer-use-linux { };
      delta-bin = callPackage ../pkg/delta-bin { };
      # On Darwin, repackage the official signed macOS DMG; on Linux, build from
      # source (vendored from nixpkgs after upstream dropped flclash).
      # Keep Flutter, GTK, and Dart FFI on one package set. Loading two
      # SQLite builds in the same process crashes sqlite3_initialize.
      flclash-bin = callPackage ../pkg/flclash-bin { };
      flclash =
        if prev.stdenv.hostPlatform.isDarwin then
          final.flclash-bin
        else
          let
            flutterPkgs = mkNixpkgs inputs.nixpkgs-flutter prev.stdenv.hostPlatform.system;
          in
          callPackage ../pkg/flclash {
            inherit (flutterPkgs)
              flutter350
              sqlite
              glib
              gtk3
              keybinder3
              libayatana-appindicator
              ;
          };
      flclash-collector = callPackage ../pkg/flclash-collector { };
      # Browser sign-in is broken until the Linux protocol branch lands upstream;
      # the same override also fixes the Wayland flags the C wrapper mangled.
      github-desktop = callPackage ../pkg/github-desktop {
        inherit (prev) github-desktop electron;
      };
      inter-noto-sans-sc = callPackage ../pkg/inter-noto-sans-sc { };
      ioskeley-chillround = callPackage ../pkg/ioskeley-chillround { };
      jscpd = callPackage ../pkg/jscpd { };
      # Vendored from nixpkgs: upstream package is unmaintained and stuck at 5.x.
      maa-assistant-arknights = callPackage ../pkg/maa-assistant-arknights { };
      # Vendored from nixpkgs: stuck at 0.5.x; link the vendored core instead of
      # the equally stale nixpkgs one.
      maa-cli = callPackage ../pkg/maa-cli {
        inherit (final)
          maa-assistant-arknights
          ;
      };
      magpie = callPackage ../pkg/magpie { };
      maka = callPackage ../pkg/maka { };
      neuve = inputs.neuve.packages.${prev.stdenv.hostPlatform.system}.neuve;
      obelisk-cli = callPackage ../pkg/obelisk-cli {
        obelisk-cli = inputs.obelisk.packages.${prev.stdenv.hostPlatform.system}.cli;
      };
      otelcol = callPackage ../pkg/otelcol { };
      raft-desktop = callPackage ../pkg/raft-desktop {
        pi = inputs.llm-agents.packages.${prev.stdenv.hostPlatform.system}.pi or null;
      };
      removemacai = callPackage ../pkg/removemacai { };
      yozai-font = callPackage ../pkg/yozai-font { };
      resource-han-rounded = callPackage ../pkg/resource-han-rounded { };
      inherit (inputs.t3code.packages.${prev.stdenv.hostPlatform.system})
        t3code
        t3code-desktop
        t3code-unwrapped
        ;
      winc = callPackage ../pkg/winc { };
      zed-editor-bin = callPackage ../pkg/zed-editor-bin { };
    };
}
