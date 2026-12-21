{
  lib,
  stdenvNoCC,
  fetchurl,
  _7zz,
}:
let
  archMap = {
    aarch64 = "arm64";
    x86_64 = "amd64";
  };
  arch =
    archMap.${stdenvNoCC.hostPlatform.parsed.cpu.name}
      or (throw "Unsupported architecture: ${stdenvNoCC.hostPlatform.parsed.cpu.name}");
  hashes = {
    arm64 = "sha256-1695ZBFJO1290HcdSNfrg7smd9o0cBNKglWkZsiJpJg=";
    amd64 = "sha256-t8915CLFYFraZoSFhRNWlEeWjujEYjpLWghn/SWCcSs=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "flclash-bin";
  version = "0.9.7";

  src = fetchurl {
    url = "https://github.com/concord-net/FlClash/releases/download/v${finalAttrs.version}/FlClash-${finalAttrs.version}-macos-${arch}.dmg";
    hash = hashes.${arch};
  };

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

  meta = {
    description = "Proxy client based on ClashMeta, repackaged from the official macOS release";
    homepage = "https://github.com/concord-net/FlClash";
    changelog = "https://github.com/concord-net/FlClash/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.darwin;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
