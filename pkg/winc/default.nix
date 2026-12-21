{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  _7zz,
  autoPatchelfHook,
  desktop-file-utils,
  dpkg,
  fontconfig,
  glibc,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  libxkbcommon,
  libxrandr,
  makeWrapper,
  poppler-utils,
  wayland,
  xdg-utils,
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  platforms = {
    x86_64-linux = {
      artifact = "linux-x64.deb";
      hash = "sha256-071xUvAqCVmR6C9MLl006e6ah+T3Leqix1vZLuk+bv0=";
    };
    aarch64-linux = {
      artifact = "linux-arm64.deb";
      hash = "sha256-2LUVyNPuBQQWIatQCB+ssU4IDCzhIF8ZujqWRdImr8w=";
    };
    aarch64-darwin = {
      artifact = "macos-arm64.dmg";
      hash = "sha256-Fr0/N7dg6I/7mfdAzoN4FhPwwXo3fMjcTJVYUbTMZyM=";
    };
    x86_64-darwin = {
      artifact = "macos-x64.dmg";
      hash = "sha256-ITyuGmCIv69QgeAogwR51QoMbY4tn+oz/73W12aVqKg=";
    };
  };
  platform = platforms.${system} or (throw "Unsupported system: ${system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "winc";
  version = "0.3.1030";

  src = fetchurl {
    url = "https://github.com/DEEIX-AI/Winc/releases/download/v${finalAttrs.version}/Winc-${finalAttrs.version}-${platform.artifact}";
    inherit (platform) hash;
  };

  sourceRoot = if isLinux then "root" else ".";

  nativeBuildInputs =
    if isLinux then
      [
        autoPatchelfHook
        dpkg
        makeWrapper
      ]
    else
      [ _7zz ];

  buildInputs = lib.optionals isLinux [
    stdenv.cc.cc.lib
  ];

  # Upstream Linux binaries link only glibc/libgcc and dlopen display/font
  # libraries at runtime. Keep them on RUNPATH instead of LD_LIBRARY_PATH so
  # shells spawned by winc-pty inherit a clean library path.
  runtimeDependencies = lib.optionals isLinux (
    map lib.getLib [
      fontconfig
      libx11
      libxcb
      libxcursor
      libxi
      libxkbcommon
      libxrandr
      wayland
    ]
  );

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  # Preserve the upstream-signed and notarized macOS app bundle intact.
  dontFixup = !isLinux;

  installPhase = ''
    runHook preInstall

    ${
      if isLinux then
        ''
          mkdir -p "$out/libexec/winc" "$out/bin" "$out/share"
          # Keep winc and winc-pty side by side so current_exe() finds winc-pty.
          install -Dm755 usr/bin/winc "$out/libexec/winc/winc"
          install -Dm755 usr/bin/winc-pty "$out/libexec/winc/winc-pty"

          cp -r usr/share/applications "$out/share/applications"
          cp -r usr/share/icons "$out/share/icons"
          cp -r usr/share/mime "$out/share/mime"
          cp -r usr/share/kio "$out/share/kio"
          cp -r usr/share/nemo "$out/share/nemo"
          install -Dm444 usr/share/doc/winc/LICENSE usr/share/doc/winc/NOTICE \
            -t "$out/share/licenses/winc"

          for entry in \
            "$out/share/applications/"*.desktop \
            "$out/share/kio/servicemenus/"*.desktop \
            "$out/share/nemo/actions/"*.nemo_action; do
            substituteInPlace "$entry" \
              --replace-fail "Exec=winc" "Exec=$out/bin/winc"
          done
        ''
      else
        ''
          app="$(find . -maxdepth 3 -name 'winc.app' -type d | head -n 1)"
          if [ -z "$app" ]; then
            echo "winc.app not found in unpacked DMG" >&2
            exit 1
          fi

          mkdir -p "$out/Applications" "$out/bin"
          cp -PR "$app" "$out/Applications/winc.app"
          ln -s ../Applications/winc.app/Contents/MacOS/winc "$out/bin/winc"
        ''
    }

    runHook postInstall
  '';

  postFixup = lib.optionalString isLinux ''
    makeWrapper "$out/libexec/winc/winc" "$out/bin/winc" \
      --suffix PATH : "${
        lib.makeBinPath [
          poppler-utils
          xdg-utils
        ]
      }"
  '';

  doInstallCheck = isLinux;
  nativeInstallCheckInputs = lib.optionals isLinux [ desktop-file-utils ];
  installCheckPhase = lib.optionalString isLinux ''
    runHook preInstallCheck

    desktop-file-validate "$out/share/applications/"*.desktop
    "$out/bin/winc" --version | grep -F "${finalAttrs.version}"
    "$out/bin/winc" --help > /dev/null

    for bin in "$out/libexec/winc/winc" "$out/libexec/winc/winc-pty"; do
      if ${glibc.bin}/bin/ldd "$bin" | grep -q 'not found'; then
        echo "unresolved shared-library dependencies in $bin" >&2
        ${glibc.bin}/bin/ldd "$bin" >&2
        exit 1
      fi
    done

    rpath="$(patchelf --print-rpath "$out/libexec/winc/winc")"
    for soname in \
      libfontconfig.so.1 \
      libwayland-client.so.0 \
      libxkbcommon.so.0 \
      libxkbcommon-x11.so.0 \
      libX11.so.6 \
      libX11-xcb.so.1 \
      libxcb.so.1 \
      libXcursor.so.1 \
      libXi.so.6 \
      libXrandr.so.2; do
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
    description = "Lighter, faster desktop code editor built with Rust and CPUI";
    homepage = "https://winc.si";
    changelog = "https://github.com/DEEIX-AI/Winc/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "winc";
  };
})
