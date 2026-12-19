{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  _7zz,
  alsa-lib,
  at-spi2-atk,
  autoPatchelfHook,
  cairo,
  callPackage,
  cups,
  dbus,
  desktop-file-utils,
  dpkg,
  expat,
  gdk-pixbuf,
  glib,
  glibc,
  gtk3,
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
  pi ? null,
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  raftPi = if pi != null then callPackage ./pi.nix { inherit pi; } else null;
  platforms = {
    x86_64-linux = {
      artifact = "amd64.deb";
      hash = "sha256-/81Q7kKZrjYile41mZCM3v5uAbZuifacgYMm7EOqJWM=";
    };
    aarch64-darwin = {
      artifact = "arm64.dmg";
      hash = "sha256-VqFECeQE6nY7sy543snhti3pA8aSqWnmvagotNgws4Q=";
    };
    x86_64-darwin = {
      artifact = "x64.dmg";
      hash = "sha256-PJoagetNk79q/aW3sfQX6DDafI0dD3BnqgAtcSjaA1M=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "raft-desktop";
  version = "1.75.0";

  src = fetchurl {
    url = "https://github.com/botiverse/desktop/releases/download/v${finalAttrs.version}/Raft-Desktop-${finalAttrs.version}-${platform.artifact}";
    inherit (platform) hash;
  };

  sourceRoot = if isLinux then "root" else ".";

  nativeBuildInputs =
    if isLinux then
      [
        autoPatchelfHook
        dpkg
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
  # child processes (such as the local Computer installer) inherit a clean env.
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

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontWrapGApps = isLinux;
  # Preserve the upstream-signed and notarized macOS app bundle intact.
  dontFixup = !isLinux;

  installPhase = ''
    runHook preInstall

    ${
      if isLinux then
        ''
          mkdir -p "$out/libexec/raft-desktop" "$out/bin" "$out/share" "$out/share/licenses/raft-desktop"
          cp -a "opt/Raft Desktop/." "$out/libexec/raft-desktop/"

          # Removing package-type ("deb") marks the Linux install as externally
          # managed so Raft Desktop disables background DebUpdater downloads.
          rm -f \
            "$out/libexec/raft-desktop/resources/package-type" \
            "$out/libexec/raft-desktop/resources/apparmor-profile"
          rm -rf "$out/libexec/raft-desktop/resources/computer-installer/linux-arm64"

          # Replace the bundled loader so Vulkan discovers /run/opengl-driver ICDs.
          rm -f "$out/libexec/raft-desktop/libvulkan.so.1"
          ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" \
            "$out/libexec/raft-desktop/libvulkan.so.1"

          cp -r usr/share/applications "$out/share/applications"
          cp -r usr/share/icons "$out/share/icons"
          substituteInPlace "$out/share/applications/raft-desktop.desktop" \
            --replace-fail "Exec=/usr/bin/raft-desktop" "Exec=$out/bin/raft-desktop"

          ln -s ../../../libexec/raft-desktop/LICENSE.electron.txt \
            "$out/share/licenses/raft-desktop/LICENSE.electron.txt"
          ln -s ../../../libexec/raft-desktop/LICENSES.chromium.html \
            "$out/share/licenses/raft-desktop/LICENSES.chromium.html"
        ''
      else
        ''
          app="$(find . -maxdepth 3 -name 'Raft Desktop.app' -type d | head -n 1)"
          if [ -z "$app" ]; then
            echo "Raft Desktop.app not found in unpacked DMG" >&2
            exit 1
          fi

          mkdir -p "$out/Applications" "$out/bin"
          cp -PR "$app" "$out/Applications/Raft Desktop.app"
          ln -s "../Applications/Raft Desktop.app/Contents/MacOS/Raft Desktop" \
            "$out/bin/raft-desktop"
        ''
    }

    runHook postInstall
  '';

  postFixup = lib.optionalString isLinux ''
    makeShellWrapper "$out/libexec/raft-desktop/raft-desktop" "$out/bin/raft-desktop" \
      "''${gappsWrapperArgs[@]}" \
      ${lib.optionalString (
        raftPi != null
      ) ''--prefix PATH : "${lib.makeBinPath [ raftPi ]}" \''}
      --suffix PATH : "${lib.makeBinPath [ xdg-utils ]}" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}"
  '';

  passthru = lib.optionalAttrs (raftPi != null) {
    pi = raftPi;
  };

  doInstallCheck = isLinux;
  nativeInstallCheckInputs = lib.optionals isLinux [ desktop-file-utils ];
  installCheckPhase = lib.optionalString isLinux ''
    runHook preInstallCheck

    desktop-file-validate "$out/share/applications/raft-desktop.desktop"
    grep -Fx "Exec=$out/bin/raft-desktop %U" "$out/share/applications/raft-desktop.desktop"
    test ! -e "$out/libexec/raft-desktop/resources/package-type"
    test -x "$out/libexec/raft-desktop/resources/computer-installer/linux-x64/raft-computer-installer"

    for elf in \
      "$out/libexec/raft-desktop/raft-desktop" \
      "$out/libexec/raft-desktop/chrome_crashpad_handler" \
      "$out/libexec/raft-desktop/chrome-sandbox" \
      "$out/libexec/raft-desktop/libffmpeg.so" \
      "$out/libexec/raft-desktop/libvk_swiftshader.so"; do
      if ${glibc.bin}/bin/ldd "$elf" | grep -q 'not found'; then
        echo "unresolved shared-library dependencies in $elf" >&2
        ${glibc.bin}/bin/ldd "$elf" >&2
        exit 1
      fi
    done

    rpath="$(patchelf --print-rpath "$out/libexec/raft-desktop/raft-desktop")"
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

  meta = {
    description = "Agent-native workspace for humans and AI agents";
    homepage = "https://raft.build";
    changelog = "https://github.com/botiverse/desktop/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.fsl11Asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "raft-desktop";
  };
})
