{
  lib,
  stdenvNoCC,
  fetchurl,
  _7zz ? null,
  dpkg ? null,
  buildFHSEnv ? null,
  pkgs,
  writeShellScript,
}:
let
  version = "0.9.7";

  sources = {
    aarch64-darwin = {
      filename = "FlClash-${version}-macos-arm64.dmg";
      hash = "sha256-1695ZBFJO1290HcdSNfrg7smd9o0cBNKglWkZsiJpJg=";
    };
    x86_64-darwin = {
      filename = "FlClash-${version}-macos-amd64.dmg";
      hash = "sha256-t8915CLFYFraZoSFhRNWlEeWjujEYjpLWghn/SWCcSs=";
    };
    x86_64-linux = {
      filename = "FlClash-${version}-linux-amd64.deb";
      hash = "sha256-5Kb0Dnf9TYZTyYZ1AS8ikGAuivc73g9uN1DGLedAqZk=";
    };
    aarch64-linux = {
      filename = "FlClash-${version}-linux-arm64.deb";
      hash = "sha256-NrKq4Yy3UoElGlINbFKLLWFZpwRNG7YVPI5bp6YTBnM=";
    };
  };

  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "Unsupported system for flclash-bin: ${stdenvNoCC.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/concord-net/FlClash/releases/download/v${version}/${source.filename}";
    inherit (source) hash;
  };

  meta = {
    description = "Proxy client based on Concord, repackaged from the official release";
    homepage = "https://github.com/concord-net/FlClash";
    changelog = "https://github.com/concord-net/FlClash/releases/tag/v${version}";
    license = lib.licenses.gpl3Plus;
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };

  darwinPkg = stdenvNoCC.mkDerivation {
    pname = "flclash-bin";
    inherit version src meta;

    nativeBuildInputs = [ _7zz ];
    sourceRoot = ".";
    dontBuild = true;

    # Keep the upstream-signed app bundle intact.
    dontFixup = true;

    installPhase = ''
      runHook preInstall

      app="$(find . -maxdepth 3 -name 'FlClash.app' -type d | head -n 1)"
      if [ -z "$app" ]; then
        echo "FlClash.app not found in unpacked DMG" >&2
        exit 1
      fi

      mkdir -p "$out/Applications"
      cp -PR "$app" "$out/Applications/FlClash.app"

      runHook postInstall
    '';
  };

  # Extract the upstream .deb verbatim without patching ELF binaries.
  # FlClashHelperService pins FlClashCore's SHA-256 and FlClashCore pins
  # libconcord_tsnet.so's SHA-256, so patchelf would break runtime verification.
  linuxUnpacked = stdenvNoCC.mkDerivation {
    pname = "flclash-bin-unpacked";
    inherit version src;

    nativeBuildInputs = [ dpkg ];
    dontUnpack = true;
    dontBuild = true;
    dontFixup = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      dpkg-deb -x "$src" "$out"
      runHook postInstall
    '';
  };

  linuxAppLibraries = with pkgs; [
    # Flutter / GTK3 GUI and native plugin runtime dependencies.
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    dbus
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    harfbuzz
    libepoxy
    libglvnd
    libsecret
    libx11
    libxcursor
    libxext
    libxi
    libxinerama
    libxkbcommon
    libxrandr
    libxrender
    mesa
    pango
    stdenv.cc.cc.lib
    wayland
  ];

  linuxFhs = buildFHSEnv {
    pname = "flclash-bin-fhs";
    inherit version;

    runScript = writeShellScript "flclash-bin-fhs-run" ''
      exec "$@"
    '';

    targetPkgs =
      pkgs: with pkgs; [
        # Concord TUN / auto-redirect runtime tools.
        stdenv.cc.cc.lib
        iproute2
        iptables
        nftables
      ];
  };

  linuxAppWrapper = writeShellScript "FlClash" ''
    # Flutter 3.50 keeps the Wayland subsurface's initial buffer scale when the
    # window changes monitors. Prefer XWayland until flutter/flutter#196476 is fixed.
    export GDK_BACKEND="''${GDK_BACKEND:-x11,wayland}"
    # In a bubblewrap user namespace SO_PEERCRED maps the root Core to the
    # overflow UID. Use nix-ld to keep the GUI in the host user namespace.
    export NIX_LD_LIBRARY_PATH="${lib.makeLibraryPath linuxAppLibraries}"
    # FlClash discovers gsettings on PATH for desktops such as Umbriel.
    export PATH="${
      lib.makeBinPath [
        pkgs.glib
        pkgs.xdg-utils
      ]
    }:$PATH"
    exec ${linuxUnpacked}/opt/FlClash/FlClash "$@"
  '';

  linuxHelperWrapper = writeShellScript "FlClashHelperService" ''
    exec ${linuxFhs}/bin/flclash-bin-fhs ${linuxUnpacked}/opt/FlClash/FlClashHelperService "$@"
  '';

  linuxPkg = stdenvNoCC.mkDerivation {
    pname = "flclash-bin";
    inherit version src;

    dontUnpack = true;
    dontBuild = true;
    dontFixup = true;

    installPhase = ''
      runHook preInstall

      mkdir -p "$out/bin" "$out/share"

      # The GUI checks the sibling helper path against the running helper's current_exe().
      ln -s ${linuxAppWrapper} "$out/bin/FlClash"
      ln -s ${linuxHelperWrapper} "$out/bin/FlClashHelperService"

      cp -r "${linuxUnpacked}/usr/share/applications" "$out/share/"
      cp -r "${linuxUnpacked}/usr/share/icons" "$out/share/"

      runHook postInstall
    '';

    passthru = {
      unpacked = linuxUnpacked;
      fhs = linuxFhs;
    };

    meta = meta // {
      mainProgram = "FlClash";
    };
  };
in
if stdenvNoCC.hostPlatform.isDarwin then darwinPkg else linuxPkg
