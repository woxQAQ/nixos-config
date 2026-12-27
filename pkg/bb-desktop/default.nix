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
  gtk3,
  imagemagick,
  jq,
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
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  version = "0.52.0";
  platforms = {
    x86_64-linux = {
      artifact = "x86_64.AppImage";
      hash = "sha256-CvXYAGek/2Z6WFiT3efPBKArYg7dcy4YbsSX15oGzIc=";
    };
    aarch64-darwin = {
      artifact = "arm64.dmg";
      hash = "sha256-9uELxd0O+fv4wigkNeyt+D6ObAxBrobo4fm9U1VLWlw=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");

  rawSrc = fetchurl {
    url = "https://github.com/get-bb/bb/releases/download/desktop-v${version}/bb-${version}-${platform.artifact}";
    inherit (platform) hash;
  };

  extractedAppImage = appimageTools.extract {
    pname = "bb-desktop";
    inherit version;
    src = rawSrc;
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "bb-desktop";
  inherit version;

  src = if isLinux then extractedAppImage else rawSrc;

  dontUnpack = isLinux;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  # bb verifies sha256 digests of bundled builtin plugin host.js files; do not
  # rewrite shebangs inside unpacked resources.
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
          appDir="$out/libexec/bb-desktop"
          mkdir -p "$appDir" "$out/bin" "$out/share/applications" "$out/share/licenses/bb-desktop"
          cp -a "${finalAttrs.src}/." "$appDir/"
          chmod -R u+w "$appDir"

          # Install desktop integration from the AppImage before removing wrapper files.
          # The AppImage only ships 1024x1024/apps/bb.png, which is not listed in
          # hicolor's index.theme (max 512x512), so launchers using QIcon::fromTheme
          # ignore it. Generate standard hicolor sizes alongside the original icon.
          cp -r "$appDir/usr/share/icons" "$out/share/icons"
          for size in 16 32 48 64 128 256 512; do
            mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
            magick "$appDir/usr/share/icons/hicolor/1024x1024/apps/bb.png" \
              -resize "''${size}x''${size}" \
              "$out/share/icons/hicolor/''${size}x''${size}/apps/bb.png"
          done
          substitute "$appDir/bb.desktop" "$out/share/applications/bb.desktop" \
            --replace-fail "Exec=AppRun %U" "Exec=$out/bin/bb-desktop %U"

          rm -rf \
            "$appDir/AppRun" \
            "$appDir/.DirIcon" \
            "$appDir/bb.desktop" \
            "$appDir/bb.png" \
            "$appDir/usr" \
            "$appDir/resources/app-update.yml"

          # Drop non-x86_64-linux native prebuilds so autoPatchelfHook only sees
          # glibc x86_64 binaries.
          unpackedMods="$appDir/resources/app.asar.unpacked/node_modules"
          rm -rf \
            "$unpackedMods/@parcel/watcher-linux-arm64-glibc" \
            "$unpackedMods/better-sqlite3/prebuilds/darwin-"* \
            "$unpackedMods/better-sqlite3/prebuilds/linux-arm64.node" \
            "$unpackedMods/better-sqlite3/prebuilds/linuxmusl-"* \
            "$unpackedMods/better-sqlite3/prebuilds/win32-"* \
            "$unpackedMods/fs-native-extensions/prebuilds/android-"* \
            "$unpackedMods/fs-native-extensions/prebuilds/darwin-"* \
            "$unpackedMods/fs-native-extensions/prebuilds/linux-arm64" \
            "$unpackedMods/fs-native-extensions/prebuilds/win32-"* \
            "$unpackedMods/node-pty/prebuilds/darwin-"* \
            "$unpackedMods/node-pty/prebuilds/linux-arm64" \
            "$unpackedMods/node-pty/prebuilds/win32-"*

          # Replace the bundled loader so Vulkan discovers /run/opengl-driver ICDs.
          rm -f "$appDir/libvulkan.so.1"
          ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" \
            "$appDir/libvulkan.so.1"

          ln -s ../../../libexec/bb-desktop/LICENSE.electron.txt \
            "$out/share/licenses/bb-desktop/LICENSE.electron.txt"
          ln -s ../../../libexec/bb-desktop/LICENSES.chromium.html \
            "$out/share/licenses/bb-desktop/LICENSES.chromium.html"
        ''
      else
        ''
          app="$(find . -maxdepth 3 -name 'bb.app' -type d | head -n 1)"
          if [ -z "$app" ]; then
            echo "bb.app not found in unpacked DMG" >&2
            exit 1
          fi

          mkdir -p "$out/Applications" "$out/bin"
          cp -PR "$app" "$out/Applications/bb.app"
          # Expose as bb-desktop to avoid colliding with bb-app's bb CLI binary.
          ln -s "../Applications/bb.app/Contents/MacOS/bb" \
            "$out/bin/bb-desktop"
        ''
    }

    runHook postInstall
  '';

  postFixup = lib.optionalString isLinux ''
    # Expose as bb-desktop so it coexists cleanly with llm-agents' bb-app CLI.
    makeShellWrapper "$out/libexec/bb-desktop/bb" "$out/bin/bb-desktop" \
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
    jq
  ];
  installCheckPhase = lib.optionalString isLinux ''
    runHook preInstallCheck

    desktop-file-validate "$out/share/applications/bb.desktop"
    grep -Fx "Exec=$out/bin/bb-desktop %U" "$out/share/applications/bb.desktop"
    for size in 16 32 48 64 128 256 512; do
      test -f "$out/share/icons/hicolor/''${size}x''${size}/apps/bb.png"
    done
    test ! -e "$out/libexec/bb-desktop/resources/app-update.yml"

    unpackedMods="$out/libexec/bb-desktop/resources/app.asar.unpacked/node_modules"
    for elf in \
      "$out/libexec/bb-desktop/bb" \
      "$out/libexec/bb-desktop/chrome_crashpad_handler" \
      "$out/libexec/bb-desktop/chrome-sandbox" \
      "$out/libexec/bb-desktop/libffmpeg.so" \
      "$out/libexec/bb-desktop/libvk_swiftshader.so" \
      "$unpackedMods/@parcel/watcher-linux-x64-glibc/watcher.node" \
      "$unpackedMods/better-sqlite3/prebuilds/linux-x64.node" \
      "$unpackedMods/fs-native-extensions/prebuilds/linux-x64/fs-native-extensions.node" \
      "$unpackedMods/node-pty/prebuilds/linux-x64/pty.node"; do
      if ${glibc.bin}/bin/ldd "$elf" | grep -q 'not found'; then
        echo "unresolved shared-library dependencies in $elf" >&2
        ${glibc.bin}/bin/ldd "$elf" >&2
        exit 1
      fi
    done

    rpath="$(patchelf --print-rpath "$out/libexec/bb-desktop/bb")"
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

    for meta in "$unpackedMods"/bb-app/server/dist/builtin-plugins/*/dist/host.meta.json; do
      want=$(jq -r .artifactDigest "$meta")
      got=$(sha256sum "$(dirname "$meta")/host.js" | cut -d' ' -f1)
      [ "$want" = "$got" ] || { echo "digest mismatch for $meta" >&2; exit 1; }
    done

    runHook postInstallCheck
  '';

  meta = {
    description = "Desktop Electron application for bb, an agentic IDE for orchestrating coding agents";
    homepage = "https://getbb.app";
    changelog = "https://getbb.app/changelog#${finalAttrs.version}";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "bb-desktop";
  };
})
