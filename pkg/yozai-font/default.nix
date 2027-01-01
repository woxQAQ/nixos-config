{
  lib,
  stdenvNoCC,
  fetchurl,
}:

# Yozai (悠哉字体): a Chinese handwriting-style rounded font derived from
# YozFont, covering GB 2312. Releases ship plain TTFs, so we fetch each
# weight individually plus the OFL text required for redistribution.
let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);
  version = pins.version;
  mkWeight =
    pin:
    fetchurl {
      url = builtins.replaceStrings [ "{version}" ] [ version ] pin.url;
      inherit (pin) hash;
    };
in
stdenvNoCC.mkDerivation {
  pname = "yozai-font";
  inherit version;

  srcs = [
    (mkWeight pins.sources.light)
    (mkWeight pins.sources.medium)
    (mkWeight pins.sources.regular)
    (fetchurl {
      name = "yozai-font-OFL.txt";
      url =
        builtins.replaceStrings [ "{version}" ] [ version ]
          pins.sources.license.url;
      hash = pins.sources.license.hash;
    })
  ];

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    for src in $srcs; do
      name=$(stripHash "$src")
      case "$name" in
        *.ttf) install -m444 -D "$src" $out/share/fonts/truetype/"$name" ;;
        *) install -m444 -D "$src" $out/share/doc/yozai-font/"$name" ;;
      esac
    done

    runHook postInstall
  '';

  meta = {
    description = "Chinese handwriting-style font derived from YozFont (悠哉字体)";
    homepage = "https://github.com/lxgw/yozai-font";
    license = lib.licenses.ofl;
    platforms = lib.platforms.all;
  };
}
