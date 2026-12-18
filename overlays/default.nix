{ inputs, ... }:
let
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

  modifications = final: prev: {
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
    agent-skills = prev.callPackage ../pkg/agent-skills { };
    chillroundf = prev.callPackage ../pkg/chillroundf { };
    computer-use-linux = prev.callPackage ../pkg/computer-use-linux { };
    delta-bin = prev.callPackage ../pkg/delta-bin { };
    # On Darwin, repackage the official signed macOS DMG; on Linux, build from
    # source (vendored from nixpkgs after upstream dropped flclash).
    # Keep Flutter, GTK, and Dart FFI on one package set. Loading two
    # SQLite builds in the same process crashes sqlite3_initialize.
    flclash-bin = prev.callPackage ../pkg/flclash-bin { };
    flclash =
      if prev.stdenv.hostPlatform.isDarwin then
        final.flclash-bin
      else
        let
          flutterPkgs = mkNixpkgs inputs.nixpkgs-flutter prev.stdenv.hostPlatform.system;
        in
        prev.callPackage ../pkg/flclash {
          inherit (flutterPkgs)
            flutter350
            sqlite
            glib
            gtk3
            keybinder3
            libayatana-appindicator
            ;
        };
    flclash-collector = prev.callPackage ../pkg/flclash-collector { };
    # Browser sign-in is broken until the Linux protocol branch lands upstream;
    # the same override also fixes the Wayland flags the C wrapper mangled.
    github-desktop = prev.callPackage ../pkg/github-desktop {
      inherit (prev) github-desktop electron;
    };
    inter-noto-sans-sc = prev.callPackage ../pkg/inter-noto-sans-sc { };
    ioskeley-chillround = prev.callPackage ../pkg/ioskeley-chillround { };
    jscpd = prev.callPackage ../pkg/jscpd { };
    # Vendored from nixpkgs: upstream package is unmaintained and stuck at 5.x.
    maa-assistant-arknights = prev.callPackage ../pkg/maa-assistant-arknights { };
    # Vendored from nixpkgs: stuck at 0.5.x; link the vendored core instead of
    # the equally stale nixpkgs one.
    maa-cli = prev.callPackage ../pkg/maa-cli {
      inherit (final)
        maa-assistant-arknights
        ;
    };
    magpie = prev.callPackage ../pkg/magpie { };
    maka = prev.callPackage ../pkg/maka { };
    neuve = prev.callPackage ../pkg/neuve { };
    obelisk-cli = prev.callPackage ../pkg/obelisk-cli {
      obelisk-cli = inputs.obelisk.packages.${prev.stdenv.hostPlatform.system}.cli;
    };
    otelcol = prev.callPackage ../pkg/otelcol { };
    raft-desktop = prev.callPackage ../pkg/raft-desktop {
      pi = inputs.llm-agents.packages.${prev.stdenv.hostPlatform.system}.pi or null;
    };
    removemacai = prev.callPackage ../pkg/removemacai { };
    yozai-font = prev.callPackage ../pkg/yozai-font { };
    resource-han-rounded = prev.callPackage ../pkg/resource-han-rounded { };
    # fetchPnpmDeps (fetcherVersion = 4) produces a different reproducible hash
    # on aarch64-darwin than on x86_64-linux for the pinned t3code rev.
    t3code-unwrapped =
      let
        unwrapped =
          inputs.t3code.packages.${prev.stdenv.hostPlatform.system}.t3code-unwrapped;
      in
      if prev.stdenv.hostPlatform.isDarwin then
        unwrapped.overrideAttrs (old: {
          pnpmDeps = old.pnpmDeps.overrideAttrs {
            outputHash = "sha256-I6ZxEp3DFggj07Pcwak/+RkfUhu9HI8VRB4c5NtKlAU=";
          };
        })
      else
        unwrapped;
    t3code =
      inputs.t3code.packages.${prev.stdenv.hostPlatform.system}.t3code.override
        {
          inherit (final) t3code-unwrapped;
        };
    t3code-desktop =
      inputs.t3code.packages.${prev.stdenv.hostPlatform.system}.t3code-desktop.override
        {
          inherit (final) t3code;
        };
    winc = prev.callPackage ../pkg/winc { };
    zed-editor-bin = prev.callPackage ../pkg/zed-editor-bin { };
  };
}
