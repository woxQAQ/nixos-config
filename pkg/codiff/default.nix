{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  alsa-lib,
  at-spi2-atk,
  autoPatchelfHook,
  cairo,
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
  unzip,
  vulkan-loader,
  wayland,
  wrapGAppsHook3,
  xdg-utils,
  monoFont ? "Ioskeley ChillRound Mono",
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  monoFontCss =
    if monoFont != null then
      "--codiff-font-mono:${builtins.toJSON monoFont}, monospace"
    else
      null;
  platforms = {
    x86_64-linux = {
      url =
        version:
        "https://github.com/nkzw-tech/codiff/releases/download/v${version}/codiff_${version}_amd64.deb";
      hash = "sha256-wRLX4e8VlepjvrnTtWabpSwDB4S9DwSKiqwXhGXKKRI=";
    };
    aarch64-darwin = {
      url =
        version:
        "https://github.com/nkzw-tech/codiff/releases/download/v${version}/Codiff-darwin-arm64-${version}.zip";
      hash = "sha256-bTkG5/HAqJwGafzgDQJ96QBJuQMYFbAdsCbcbXkGIUg=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "codiff";
  version = "1.25.0";

  src = fetchurl {
    url = platform.url finalAttrs.version;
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
      [ unzip ];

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
    libxkbfile
    libxrandr
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
  ];

  # Electron dlopens GPU, Wayland, audio, tray, notification, and keyring
  # libraries at runtime. Keep them on RUNPATH rather than LD_LIBRARY_PATH so
  # shells, git, and review agents spawned by Codiff inherit a clean env.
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
          mkdir -p \
            "$out/libexec/codiff" \
            "$out/bin" \
            "$out/share/applications" \
            "$out/share/pixmaps" \
            "$out/share/licenses/codiff"
          cp -a usr/lib/codiff/. "$out/libexec/codiff/"

          # Drop non-Linux prebuilds bundled in node-pty.
          rm -rf \
            "$out/libexec/codiff/resources/app/node_modules/node-pty/prebuilds/darwin-"* \
            "$out/libexec/codiff/resources/app/node_modules/node-pty/prebuilds/win32-"*

          # Replace the bundled loader so Vulkan discovers /run/opengl-driver ICDs.
          rm -f "$out/libexec/codiff/libvulkan.so.1"
          ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" \
            "$out/libexec/codiff/libvulkan.so.1"

          ${lib.optionalString (monoFontCss != null) ''
            # Override the bundled Fira Code monospace stack across diff, UI, and embedded terminal views.
            shopt -s nullglob
            css_files=("$out/libexec/codiff/resources/app/dist/assets/"index-*.css)
            shopt -u nullglob
            if [ "''${#css_files[@]}" -ne 1 ]; then
              echo "expected one index-*.css bundle, found ''${#css_files[@]}" >&2
              exit 1
            fi
            substituteInPlace "''${css_files[0]}" \
              --replace-fail '--codiff-font-mono:"Fira Code", monospace' \
              ${lib.escapeShellArg monoFontCss}
          ''}

          mv "$out/libexec/codiff/codiff" "$out/libexec/codiff/.codiff-unwrapped"

          # The Rust CLI gateway resolves codiff-app relative to its real path.
          ln -s ../libexec/codiff/resources/app/bin/codiff "$out/bin/codiff"

          install -Dm644 usr/share/applications/codiff.desktop \
            "$out/share/applications/codiff.desktop"
          substituteInPlace "$out/share/applications/codiff.desktop" \
            --replace-fail "Exec=/usr/lib/codiff/codiff" "Exec=$out/libexec/codiff/codiff"
          install -Dm644 usr/share/pixmaps/codiff.png \
            "$out/share/pixmaps/codiff.png"

          ln -s ../../../libexec/codiff/resources/app/LICENSE \
            "$out/share/licenses/codiff/LICENSE"
          ln -s ../../../libexec/codiff/LICENSES.chromium.html \
            "$out/share/licenses/codiff/LICENSES.chromium.html"
        ''
      else
        ''
          app="$(find . -maxdepth 3 -name 'Codiff.app' -type d | head -n 1)"
          if [ -z "$app" ]; then
            echo "Codiff.app not found in unpacked archive" >&2
            exit 1
          fi

          mkdir -p "$out/Applications" "$out/bin"
          cp -PR "$app" "$out/Applications/Codiff.app"
          ln -s ../Applications/Codiff.app/Contents/Resources/app/bin/codiff \
            "$out/bin/codiff"
        ''
    }

    runHook postInstall
  '';

  postFixup = lib.optionalString isLinux ''
    # codiff-app invokes this path both as the GUI Electron app and with
    # ELECTRON_RUN_AS_NODE=1 for Node CLI helpers, so only inject Ozone flags
    # when running in GUI mode.
    makeShellWrapper "$out/libexec/codiff/.codiff-unwrapped" "$out/libexec/codiff/codiff" \
      "''${gappsWrapperArgs[@]}" \
      --suffix PATH : "${lib.makeBinPath [ xdg-utils ]}" \
      --run 'if [ -z "''${ELECTRON_RUN_AS_NODE:-}" ] && [ -n "''${NIXOS_OZONE_WL:-}" ] && [ -n "''${WAYLAND_DISPLAY:-}" ]; then set -- --ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true "$@"; fi'
  '';

  doInstallCheck = isLinux;
  nativeInstallCheckInputs = lib.optionals isLinux [ desktop-file-utils ];
  installCheckPhase = lib.optionalString isLinux ''
    runHook preInstallCheck

    desktop-file-validate "$out/share/applications/codiff.desktop"
    grep -Fx "Exec=$out/libexec/codiff/codiff %U" "$out/share/applications/codiff.desktop"
    ${lib.optionalString (monoFontCss != null) ''
      grep -Fq -- ${lib.escapeShellArg monoFontCss} \
        "$out/libexec/codiff/resources/app/dist/assets/"index-*.css
    ''}
    "$out/bin/codiff" --version | grep -F "${finalAttrs.version}"
    "$out/bin/codiff" --tui --version | grep -F "${finalAttrs.version}"
    "$out/bin/codiff" --help > /dev/null

    # Ensure Node mode (used by codiff setup/--share/--completions) does not
    # receive Chromium Ozone flags on Wayland.
    ELECTRON_RUN_AS_NODE=1 NIXOS_OZONE_WL=1 WAYLAND_DISPLAY=wayland-1 \
      "$out/libexec/codiff/codiff" -e 'process.exit(0)'

    for elf in \
      "$out/libexec/codiff/.codiff-unwrapped" \
      "$out/libexec/codiff/chrome_crashpad_handler" \
      "$out/libexec/codiff/chrome-sandbox" \
      "$out/libexec/codiff/libffmpeg.so" \
      "$out/libexec/codiff/libvk_swiftshader.so" \
      "$out/libexec/codiff/resources/app/bin/codiff" \
      "$out/libexec/codiff/resources/app/node_modules/native-keymap/bin/linux-x64-150/native-keymap.node" \
      "$out/libexec/codiff/resources/app/node_modules/node-pty/bin/linux-x64-150/node-pty.node"; do
      if ${glibc.bin}/bin/ldd "$elf" | grep -q 'not found'; then
        echo "unresolved shared-library dependencies in $elf" >&2
        ${glibc.bin}/bin/ldd "$elf" >&2
        exit 1
      fi
    done

    rpath="$(patchelf --print-rpath "$out/libexec/codiff/.codiff-unwrapped")"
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
    description = "Fast local diff viewer for desktop and terminal";
    homepage = "https://codiff.dev";
    changelog = "https://github.com/nkzw-tech/codiff/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "codiff";
  };
})
