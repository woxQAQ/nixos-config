{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:
let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "removemacai";
  version = pins.version;

  src = fetchurl {
    url =
      builtins.replaceStrings [ "{version}" ] [ finalAttrs.version ]
        pins.sources.default.url;
    hash = pins.sources.default.hash;
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";
  dontBuild = true;

  # Preserve the app bundle's upstream ad-hoc signature.
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/Applications"
    cp -R RemoveMacAI.app "$out/Applications/"

    runHook postInstall
  '';

  meta = {
    description = "Debloat macOS and disable Apple Intelligence";
    homepage = "https://github.com/omlahore/RemoveMacAI";
    changelog = "https://github.com/omlahore/RemoveMacAI/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
