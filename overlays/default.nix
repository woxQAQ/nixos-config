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
      # Zero-argument packages from pkg/; dbeaver-bin is wrapped by its HM
      # module instead of being exposed here, and sparkle/v2dat are not exported.
      localPackages = builtins.listToAttrs (
        map
          (name: {
            inherit name;
            value = callPackage (../pkg + "/${name}") { };
          })
          [
            "agent-skills"
            "altserver-linux"
            "artideck"
            "bb-desktop"
            "chillroundf"
            "codiff"
            "computer-use-linux"
            "delta-bin"
            "flclash-bin"
            "flclash-collector"
            "inter-noto-sans-sc"
            "ioskeley-chillround"
            "jscpd"
            "lody"
            "maa-assistant-arknights"
            "magpie"
            "maka"
            "otelcol"
            "removemacai"
            "yozai-font"
            "resource-han-rounded"
            "winc"
            "zed-editor-bin"
          ]
      );
    in
    localPackages
    // {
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

      # Repackage official releases: signed .dmg on macOS, FHS-wrapped .deb on
      # Linux (avoids patching ELF binaries whose SHA-256 chain is verified at runtime).
      flclash = final.flclash-bin;
      # Browser sign-in is broken until the Linux protocol branch lands upstream;
      # the same override also fixes the Wayland flags the C wrapper mangled.
      github-desktop = callPackage ../pkg/github-desktop {
        inherit (prev) github-desktop electron;
      };
      # Vendored MAA stack: nixpkgs' maa-assistant-arknights is stuck at 5.x and
      # maa-cli at 0.5.x; link the vendored core instead of nixpkgs' stale one.
      maa-cli = callPackage ../pkg/maa-cli {
        inherit (final) maa-assistant-arknights;
      };
      obelisk-cli = callPackage ../pkg/obelisk-cli {
        obelisk-cli = inputs.obelisk.packages.${prev.stdenv.hostPlatform.system}.cli;
      };
      raft-desktop = callPackage ../pkg/raft-desktop {
        pi = inputs.llm-agents.packages.${prev.stdenv.hostPlatform.system}.pi or null;
      };
    };
}
