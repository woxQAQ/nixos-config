{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  _7zz,
  alsa-lib,
  appimageTools,
  at-spi2-atk,
  autoPatchelfHook,
  cairo,
  cups,
  dbus,
  desktop-file-utils,
  expat,
  gdk-pixbuf,
  git,
  glib,
  glibc,
  gnutar,
  gtk3,
  imagemagick,
  libGL,
  libayatana-appindicator,
  libdrm,
  libgbm,
  libnotify,
  libpulseaudio,
  libsecret,
  libuuid,
  libx11,
  libxcb,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxkbcommon,
  libxkbfile,
  libxrandr,
  libxscrnsaver,
  libxshmfence,
  libxtst,
  makeShellWrapper,
  nspr,
  nss,
  pango,
  pciutils,
  pipewire,
  speechd-minimal,
  systemd,
  vulkan-loader,
  wayland,
  wrapGAppsHook3,
  xdg-utils,
  zstd,
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  version = "0.127.0";
  platforms = {
    x86_64-linux = {
      artifact = "x86_64.AppImage";
      hash = "sha256-5F+H52tTqBTej1k8+PXRV9WaneLEpN4aJb0cEcSmZpk=";
    };
    aarch64-darwin = {
      artifact = "arm64.dmg";
      hash = "sha256-dY8wI31S/CM3cWVjsFYeWvpfp23O3Izj22cSwUMPvfo=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");

  rawSrc = fetchurl {
    url = "https://github.com/LodyAI/Lody/releases/download/lody-electron-v${version}/Lody-${version}-${platform.artifact}";
    inherit (platform) hash;
  };

  extractedAppImage = appimageTools.extract {
    pname = "lody";
    inherit version;
    src = rawSrc;
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "lody";
  inherit version;

  src = if isLinux then extractedAppImage else rawSrc;

  dontUnpack = isLinux;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchShebangs = isLinux;
  dontWrapGApps = isLinux;
  # Preserve the upstream-signed and notarized macOS app bundle intact.
  dontFixup = !isLinux;

  nativeBuildInputs =
    if isLinux then
      [
        autoPatchelfHook
        imagemagick
        makeShellWrapper
        wrapGAppsHook3
      ]
    else
      [ _7zz ];

  buildInputs = lib.optionals isLinux [
    alsa-lib
    at-spi2-atk
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libdrm
    libgbm
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
  ];

  # Electron dlopens GPU, Wayland, audio, tray, notification, and keyring
  # libraries at runtime. Keep them on RUNPATH rather than LD_LIBRARY_PATH so
  # child processes (such as coding agents and user tools) inherit a clean env.
  runtimeDependencies = lib.optionals isLinux (
    map lib.getLib [
      libGL
      libayatana-appindicator
      libnotify
      libpulseaudio
      libsecret
      libuuid
      libxcursor
      libxi
      libxkbfile
      libxscrnsaver
      libxshmfence
      libxtst
      pciutils
      pipewire
      speechd-minimal
      systemd
      vulkan-loader
      wayland
    ]
  );

  installPhase = ''
    runHook preInstall

    ${
      if isLinux then
        ''
          appDir="$out/libexec/lody"
          mkdir -p "$appDir" "$out/bin" "$out/share/applications" "$out/share/licenses/lody"
          cp -a "${finalAttrs.src}/." "$appDir/"
          chmod -R u+w "$appDir"

          # Install desktop integration from the AppImage before removing wrapper files.
          # The AppImage only ships 512x512/apps/lodyDesktop.png; generate standard
          # hicolor sizes alongside the original icon.
          cp -r "$appDir/usr/share/icons" "$out/share/icons"
          for size in 16 32 48 64 128 256; do
            mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
            magick "$appDir/usr/share/icons/hicolor/512x512/apps/lodyDesktop.png" \
              -resize "''${size}x''${size}" \
              "$out/share/icons/hicolor/''${size}x''${size}/apps/lodyDesktop.png"
          done
          substitute "$appDir/ai.lody.desktop.desktop" "$out/share/applications/ai.lody.desktop.desktop" \
            --replace-fail "Exec=AppRun --no-sandbox %U" "Exec=$out/bin/lody %U"

          rm -rf \
            "$appDir/AppRun" \
            "$appDir/.DirIcon" \
            "$appDir/ai.lody.desktop.desktop" \
            "$appDir/lodyDesktop.png" \
            "$appDir/usr" \
            "$appDir/resources/app-update.yml"

          # Drop non-x86_64-linux glibc native prebuilds so autoPatchelfHook only
          # sees glibc x86_64 binaries.
          unpackedMods="$appDir/resources/app.asar.unpacked/node_modules"
          rm -rf \
            "$unpackedMods/zigpty/prebuilds/zigpty.darwin-"* \
            "$unpackedMods/zigpty/prebuilds/zigpty.linux-arm64"* \
            "$unpackedMods/zigpty/prebuilds/zigpty.linux-x64-musl.node" \
            "$unpackedMods/zigpty/prebuilds/zigpty.win32-"*

          # Replace the bundled loader so Vulkan discovers /run/opengl-driver ICDs.
          rm -f "$appDir/libvulkan.so.1"
          ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" \
            "$appDir/libvulkan.so.1"

          ln -s ../../../libexec/lody/LICENSE.electron.txt \
            "$out/share/licenses/lody/LICENSE.electron.txt"
          ln -s ../../../libexec/lody/LICENSES.chromium.html \
            "$out/share/licenses/lody/LICENSES.chromium.html"
        ''
      else
        ''
          app="$(find . -maxdepth 3 -name 'Lody.app' -type d | head -n 1)"
          if [ -z "$app" ]; then
            echo "Lody.app not found in unpacked DMG" >&2
            exit 1
          fi

          mkdir -p "$out/Applications" "$out/bin"
          cp -PR "$app" "$out/Applications/Lody.app"
          ln -s "../Applications/Lody.app/Contents/MacOS/Lody" \
            "$out/bin/lody"
        ''
    }

    runHook postInstall
  '';

  postFixup = lib.optionalString isLinux ''
    makeShellWrapper "$out/libexec/lody/lodyDesktop" "$out/bin/lody" \
      "''${gappsWrapperArgs[@]}" \
      --suffix PATH : "${
        lib.makeBinPath [
          git
          xdg-utils
        ]
      }" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}"
  '';

  doInstallCheck = isLinux;
  nativeInstallCheckInputs = lib.optionals isLinux [
    desktop-file-utils
  ];
  installCheckPhase = lib.optionalString isLinux ''
    runHook preInstallCheck

    desktop-file-validate "$out/share/applications/ai.lody.desktop.desktop"
    grep -Fx "Exec=$out/bin/lody %U" "$out/share/applications/ai.lody.desktop.desktop"
    for size in 16 32 48 64 128 256 512; do
      test -f "$out/share/icons/hicolor/''${size}x''${size}/apps/lodyDesktop.png"
    done
    test ! -e "$out/libexec/lody/resources/app-update.yml"

    unpacked="$out/libexec/lody/resources/app.asar.unpacked"
    for elf in \
      "$out/libexec/lody/lodyDesktop" \
      "$out/libexec/lody/chrome_crashpad_handler" \
      "$out/libexec/lody/libffmpeg.so" \
      "$out/libexec/lody/libvk_swiftshader.so" \
      "$unpacked/node_modules/better-sqlite3/prebuilds/linux-x64.node" \
      "$unpacked/node_modules/zigpty/prebuilds/zigpty.linux-x64.node" \
      "$unpacked/resources/cli/lody" \
      "$unpacked/resources/cli/node_modules/better-sqlite3/prebuilds/linux-x64.node" \
      "$unpacked/resources/cli/node_modules/@loro-dev/loro-repo-engine-linux-x64-gnu/loro-repo-engine.linux-x64-gnu.node" \
      "$unpacked/resources/cli/node_modules/@loro-dev/roost-node/roost.linux-x64-gnu.node" \
      "$unpacked/resources/cli/node_modules/@lydell/node-pty-linux-x64/prebuilds/linux-x64/pty.node" \
      "$unpacked/resources/cli/node_modules/@sorbetai/acp/node_modules/@sorbetai/acp-linux-x64/bin/sorbet-acp-connector"; do
      if ${glibc.bin}/bin/ldd "$elf" | grep -q 'not found'; then
        echo "unresolved shared-library dependencies in $elf" >&2
        ${glibc.bin}/bin/ldd "$elf" >&2
        exit 1
      fi
    done

    rpath="$(patchelf --print-rpath "$out/libexec/lody/lodyDesktop")"
    for soname in \
      libEGL.so.1 \
      libGL.so.1 \
      libXcursor.so.1 \
      libXi.so.6 \
      libXss.so.1 \
      libXtst.so.6 \
      libayatana-appindicator3.so.1 \
      libnotify.so.4 \
      libpipewire-0.3.so.0 \
      libpulse.so.0 \
      libsecret-1.so.0 \
      libuuid.so.1 \
      libvulkan.so.1 \
      libwayland-client.so.0 \
      libwayland-egl.so.1; do
      found=0
      IFS=: read -r -a rpath_dirs <<< "$rpath"
      for dir in "''${rpath_dirs[@]}"; do
        if [ -e "$dir/$soname" ]; then
          found=1
          break
        fi
      done
      if [ "$found" -ne 1 ]; then
        echo "missing dlopen runtime library $soname in RUNPATH: $rpath" >&2
        exit 1
      fi
    done

    runHook postInstallCheck
  '';

  passthru = {
    managedRuntimes = import ./runtimes.nix {
      inherit
        lib
        stdenv
        stdenvNoCC
        fetchurl
        autoPatchelfHook
        gnutar
        zstd
        ;
    };
  };

  meta = {
    description = "Desktop workspace for coding agents";
    homepage = "https://lody.ai";
    changelog = "https://github.com/LodyAI/Lody/releases/tag/lody-electron-v${finalAttrs.version}";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "lody";
  };
})
