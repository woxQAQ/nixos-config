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
  pname = "chillroundf";
  version = pins.version;

  src = fetchurl {
    url =
      builtins.replaceStrings [ "{version}" ] [ finalAttrs.version ]
        pins.sources.default.url;
    hash = pins.sources.default.hash;
  };

  sourceRoot = "ChillRoundF_v${finalAttrs.version}";

  nativeBuildInputs = [ unzip ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    # Install only TTFs to avoid duplicate faces from the bundled OTFs.
    install -m444 -Dt "$out/share/fonts/truetype" ./*.ttf
    install -m444 -D LICENSE.txt "$out/share/doc/chillroundf/LICENSE.txt"

    runHook postInstall
  '';

  meta = {
    description = "Chinese rounded font family with regular and bold weights (寒蝉全圆体)";
    homepage = "https://github.com/Warren2060/ChillRound";
    license = lib.licenses.ofl;
    platforms = lib.platforms.all;
  };
})
