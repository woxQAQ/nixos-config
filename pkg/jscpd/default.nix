{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  platforms = {
    x86_64-linux = {
      target = "linux-x64-musl";
      hash = "sha256-KRRS1gBeP6F7UxVSv3b4f/hbxK4xUz4MF6eZf4QHmGg=";
    };
    aarch64-linux = {
      target = "linux-arm64-musl";
      hash = "sha256-82OHU0iBf46ZnKCQJmsSZbopMi1rXR9igKoNE2qxyp4=";
    };
    aarch64-darwin = {
      target = "darwin-arm64";
      hash = "sha256-4RnExTiBGK00inmcR4WJ960PpwfAt8gZ1v68lPb5hSI=";
    };
    x86_64-darwin = {
      target = "darwin-x64";
      hash = "sha256-fluBoLMPHSYb+c2NjnK+Q/DOVaVKk3TxEREjuyk2I2I=";
    };
  };
  platform =
    platforms.${stdenvNoCC.hostPlatform.system}
      or (throw "Unsupported system: ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "jscpd";
  version = "5.4.3";

  src = fetchurl {
    url = "https://github.com/kucherenko/jscpd/releases/download/v${finalAttrs.version}/jscpd-${platform.target}.tar.gz";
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
    platforms = builtins.attrNames platforms;
    mainProgram = "jscpd";
  };
})
