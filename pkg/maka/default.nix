{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  copyDesktopItems,
  makeDesktopItem,
  makeWrapper,
  wrapGAppsHook4,
  cairo,
  fontconfig,
  gdk-pixbuf,
  glib,
  glib-networking,
  graphene,
  gsettings-desktop-schemas,
  gtk4,
  harfbuzz,
  libx11,
  libxi,
  libxkbcommon,
  pango,
  xdg-utils,
}:
let
  isLinux = stdenvNoCC.hostPlatform.isLinux;
  platforms = {
    x86_64-linux = {
      pkg = "cli-linux-x64-gnu";
      hash = "sha256-IUsFm9Q3AuqaBqa1GHfpET6etqt/mOTigFhAvJ5/7pc=";
    };
    aarch64-linux = {
      pkg = "cli-linux-arm64-gnu";
      hash = "sha256-X0nPlspEC58Jh4k4se2uex+P6Gy3T/YaHHmbBB7DXxQ=";
    };
    aarch64-darwin = {
      pkg = "cli-darwin-arm64";
      hash = "sha256-KSCfuD7uPAlD66Pa8PPnBWV8/KmtWbzKb55jLeEJwco=";
    };
  };
  platform = platforms.${stdenvNoCC.hostPlatform.system};
  desktopIcon = fetchurl {
    url = "https://raw.githubusercontent.com/apache/maka/01f49427d622/assets/logo.png";
    hash = "sha256-XAhORB7z1UlO7Yu62Uq6rvKv/TNkVJHwWqsw2n3Wgz0=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "maka";
  version = "0.3.0-nightly.20261206.62";

  src = fetchurl {
    url = "https://registry.npmjs.org/@maka-agent/${platform.pkg}/-/${platform.pkg}-${finalAttrs.version}.tgz";
    inherit (platform) hash;
  };

  nativeBuildInputs = lib.optionals isLinux [
    autoPatchelfHook
    copyDesktopItems
    makeWrapper
    wrapGAppsHook4
  ];

  buildInputs = lib.optionals isLinux [
    cairo
    fontconfig
    gdk-pixbuf
    glib
    glib-networking
    graphene
    gsettings-desktop-schemas
    gtk4
    harfbuzz
    libx11
    libxi
    libxkbcommon
    pango
    stdenv.cc.cc.lib
  ];

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontWrapGApps = isLinux;
  # Preserve signed macOS app bundle payloads as shipped.
  dontFixup = !isLinux;

  desktopItems = lib.optionals isLinux [
    (makeDesktopItem {
      name = "org.apache.maka.desktop";
      desktopName = "Maka";
      comment = "Apache Maka (incubating) local-first agent workspace";
      exec = "maka-desktop-shell";
      icon = "org.apache.maka.desktop";
      startupWMClass = "org.apache.maka.desktop";
      categories = [
        "Development"
        "Utility"
      ];
    })
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/libexec/maka" "$out/bin" "$out/share/licenses/maka"
    cp -a bin/. "$out/libexec/maka/"
    install -Dm444 DISCLAIMER LICENSE NOTICE THIRD_PARTY_NOTICES.txt "$out/share/licenses/maka/"

    ${
      if isLinux then
        ''
          install -Dm444 "${desktopIcon}" \
            "$out/share/icons/hicolor/1024x1024/apps/org.apache.maka.desktop.png"
        ''
      else
        ''
          mkdir -p "$out/Applications"
          ln -s ../libexec/maka/maka "$out/bin/maka"
          ln -s ../libexec/maka/Maka.app "$out/Applications/Maka.app"
        ''
    }

    runHook postInstall
  '';

  # Keep real binaries side-by-side under libexec/maka so current_exe() locates
  # maka-desktop-shell and maka-python-worker next to maka.
  postFixup = lib.optionalString isLinux ''
    makeWrapper "$out/libexec/maka/maka" "$out/bin/maka" \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}"
    makeWrapper "$out/libexec/maka/maka-desktop-shell" "$out/bin/maka-desktop-shell" \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/maka" --help > /dev/null
    runHook postInstallCheck
  '';

  meta = {
    description = "Apache Maka (incubating), a local-first agent workspace for terminal and desktop";
    homepage = "https://github.com/apache/maka";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames platforms;
    mainProgram = "maka";
  };
})
