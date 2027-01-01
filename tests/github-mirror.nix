# Verification tests for lib/github-mirror.nix and in-tree GitHub mirror wiring.
#
# Run with:
#   nix eval --impure --json --expr 'import ./tests/github-mirror.nix { flake = builtins.getFlake (toString ./.); }'
{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  linuxHost = flake.nixosConfigurations.woxQAQ;
  darwinHost = flake.darwinConfigurations.woxMac;
  linuxPkgs = linuxHost.pkgs;
  darwinPkgs = darwinHost.pkgs;
  mirrorLib = (import ../lib { inherit lib; }).mkGithubMirror linuxPkgs;
  inherit (mirrorLib) mirrors npmMirrors cratesMirrors;

  expectedFor = url: (map (prefix: "${prefix}${url}") mirrors) ++ [ url ];
  expectedNpmFor =
    url:
    let
      path = lib.removePrefix "https://registry.npmjs.org/" url;
    in
    (map (prefix: "${prefix}${path}") npmMirrors) ++ [ url ];

  inherit (linuxPkgs) magpie maka;
  magpieUrl = "https://github.com/yetone/magpie/releases/download/v${magpie.version}/magpie-linux-amd64";
  magpieIconUrl = "https://raw.githubusercontent.com/yetone/magpie/v${magpie.version}/build/icon/magpie.svg";

  delta = linuxPkgs.delta-bin;
  deltaUrl = "https://releases.delta.dev/releases/stable/${delta.version}/delta-linux-x86_64.tar.gz";

  makaUrl = "https://registry.npmjs.org/@maka-agent/cli-linux-x64-gnu/-/cli-linux-x64-gnu-${maka.version}.tgz";

  maa = linuxPkgs.maa-assistant-arknights;
  maaUrl = "https://github.com/MaaAssistantArknights/MaaAssistantArknights/archive/refs/tags/v${maa.version}.tar.gz";
  fastdeploy =
    lib.findFirst (p: (p.pname or "") == "fastdeploy-ppocr")
      (throw "fastdeploy-ppocr not found in maa-assistant-arknights.buildInputs")
      maa.buildInputs;
  fastdeployUrl = "https://github.com/MaaXYZ/FastDeploy/archive/${fastdeploy.src.rev}.tar.gz";

  flclash = linuxPkgs.flclash;
  flclashUrl = "https://github.com/concord-net/FlClash/releases/download/v${flclash.version}/FlClash-${flclash.version}-linux-amd64.deb";
  mirroredSubmoduleSrc = mirrorLib.fetchFromGitHub {
    owner = "concord-net";
    repo = "FlClash";
    tag = "v${flclash.version}";
    hash = lib.fakeHash;
    fetchSubmodules = true;
  };
  vanillaSubmoduleSrc = linuxPkgs.fetchFromGitHub {
    owner = "concord-net";
    repo = "FlClash";
    tag = "v${flclash.version}";
    hash = lib.fakeHash;
    fetchSubmodules = true;
  };
  vanillaMaaCliCargoDeps = linuxPkgs.rustPlatform.fetchCargoVendor {
    pname = linuxPkgs.maa-cli.pname;
    inherit (linuxPkgs.maa-cli) version src;
    hash = linuxPkgs.maa-cli.cargoDeps.vendorStaging.outputHash;
  };

  waydroidHelper =
    lib.findFirst (p: (p.pname or "") == "waydroid-helper")
      (throw "waydroid-helper not found in woxQAQ environment.systemPackages")
      linuxHost.config.environment.systemPackages;
  waydroidUrl = "https://github.com/waydroid-helper/waydroid-helper/archive/refs/tags/v${waydroidHelper.version}.tar.gz";

  darwinHome = builtins.head (
    builtins.attrValues darwinHost.config.home-manager.users
  );
  rimeIce = darwinHome.home.file."Library/Rime".source;
  rimeIceUrl = "https://github.com/iDvel/rime-ice/archive/refs/tags/${rimeIce.tag}.tar.gz";

  vanillaMagpieSrc = linuxPkgs.fetchurl {
    url = magpieUrl;
    hash = magpie.src.outputHash;
  };
  vanillaMakaSrc = linuxPkgs.fetchurl {
    url = makaUrl;
    hash = maka.src.outputHash;
  };
  vanillaMaaSrc = linuxPkgs.fetchFromGitHub {
    owner = "MaaAssistantArknights";
    repo = "MaaAssistantArknights";
    tag = "v${maa.version}";
    hash = maa.src.outputHash;
  };
  vanillaFlclashSrc = linuxPkgs.fetchurl {
    url = flclashUrl;
    hash = flclash.src.outputHash;
  };

  privateFetchurl = mirrorLib.fetchurl {
    url = "https://github.com/example/private/releases/download/v1/file.tar.gz";
    hash = lib.fakeHash;
    netrcPhase = "touch netrc";
  };
  privateFetchFromGitHub = mirrorLib.fetchFromGitHub {
    owner = "example";
    repo = "private";
    rev = "0123456789abcdef0123456789abcdef01234567";
    hash = lib.fakeHash;
    private = true;
  };
  privateFetchGit = mirrorLib.fetchFromGitHub {
    owner = "example";
    repo = "private";
    rev = "0123456789abcdef0123456789abcdef01234567";
    hash = lib.fakeHash;
    private = true;
    fetchSubmodules = true;
  };
  unmirroredNixpkgs = linuxPkgs.fetchurl {
    url = magpieUrl;
    hash = lib.fakeHash;
  };
in
{
  mirrorsConfig =
    assert builtins.length mirrors >= 2;
    assert lib.all (prefix: lib.hasSuffix "/" prefix) mirrors;
    true;

  releaseFetchurl =
    assert magpie.src.urls == expectedFor magpieUrl;
    assert magpie.src.url == magpieUrl;
    assert lib.elem "--connect-timeout" magpie.src.curlOptsList;
    assert magpie.src.outPath == vanillaMagpieSrc.outPath;
    assert flclash.src.urls == expectedFor flclashUrl;
    assert flclash.src.outPath == vanillaFlclashSrc.outPath;
    true;

  rawFetchurl =
    assert magpie.icon.urls == expectedFor magpieIconUrl;
    assert magpie.icon.url == magpieIconUrl;
    true;

  npmFetchurl =
    assert maka.src.urls == expectedNpmFor makaUrl;
    assert maka.src.url == makaUrl;
    assert lib.elem "--connect-timeout" maka.src.curlOptsList;
    assert maka.src.outPath == vanillaMakaSrc.outPath;
    true;

  nonMirroredUntouched =
    assert delta.src.urls == [ deltaUrl ];
    assert !(lib.elem "--connect-timeout" delta.src.curlOptsList);
    true;

  fetchFromGitHubTarball =
    assert maa.src.urls == expectedFor maaUrl;
    assert maa.src.outPath == vanillaMaaSrc.outPath;
    assert fastdeploy.src.urls == expectedFor fastdeployUrl;
    assert waydroidHelper.src.urls == expectedFor waydroidUrl;
    assert waydroidHelper.src.tag == "v${waydroidHelper.version}";
    true;

  darwinRimeIce =
    assert rimeIce.urls == expectedFor rimeIceUrl;
    assert darwinPkgs.fetchurl != mirrorLib.fetchurl;
    true;

  fetchFromGitHubSubmodules =
    assert lib.any (lib.hasSuffix "fetchgit-mirror-builder.sh") (
      map toString mirroredSubmoduleSrc.args
    );
    assert mirroredSubmoduleSrc.githubMirrorPrefixes == mirrors;
    assert mirroredSubmoduleSrc.outPath == vanillaSubmoduleSrc.outPath;
    true;

  cargoVendorMirror =
    assert
      linuxPkgs.maa-cli.cargoDeps.vendorStaging.cratesMirrorPrefixes == cratesMirrors;
    assert linuxPkgs.maa-cli.cargoDeps.outPath == vanillaMaaCliCargoDeps.outPath;
    true;

  privateAndNixpkgsIsolation =
    assert
      privateFetchurl.urls == [
        "https://github.com/example/private/releases/download/v1/file.tar.gz"
      ];
    assert
      !(lib.any (
        u: lib.hasPrefix (builtins.head mirrors) u
      ) privateFetchFromGitHub.urls);
    assert privateFetchGit.githubMirrorPrefixes == [ ];
    assert
      !(lib.any (lib.hasSuffix "fetchgit-mirror-builder.sh") (
        map toString privateFetchGit.args
      ));
    assert unmirroredNixpkgs.urls == [ magpieUrl ];
    true;
}
