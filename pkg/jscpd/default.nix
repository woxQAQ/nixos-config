{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);
  platform =
    pins.sources.${stdenvNoCC.hostPlatform.system}
      or (throw "Unsupported system: ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "jscpd";
  version = pins.version;

  src = fetchurl {
    url =
      builtins.replaceStrings [ "{version}" ] [ finalAttrs.version ]
        platform.url;
    inherit (platform) hash;
  };

  sourceRoot = ".";
  dontConfigure = true;
  dontBuild = true;
  # Linux releases are stripped static musl binaries; macOS releases keep upstream signatures.
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 jscpd "$out/bin/jscpd"
    install -Dm444 LICENSE "$out/share/licenses/jscpd/LICENSE"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    test "$("$out/bin/jscpd" --version)" = "jscpd ${finalAttrs.version}"
    "$out/bin/jscpd" --help > /dev/null

    runHook postInstallCheck
  '';

  meta = {
    description = "Copy/paste detector for programming source code";
    homepage = "https://jscpd.dev";
    changelog = "https://github.com/kucherenko/jscpd/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames pins.sources;
    mainProgram = "jscpd";
  };
})
