{
  lib,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  makeWrapper,
  nodejs,
}:
let
  # Companion skill teaching agents to query session history through this CLI.
  skill = fetchFromGitHub {
    owner = "tommy0103";
    repo = "obelisk-skill";
    rev = "4eb18f43039f951159ce17a0bf5ea3ef233a6bae";
    hash = "sha256-pDqy9cXYqlX4eDl1boezSEXbDJ/iH718WYcjdoDT0lA=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "obelisk";
  version = "0.4.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/@obelisk-apps/cli/-/cli-${finalAttrs.version}.tgz";
    hash = "sha256-+ccwsg5rer1MzxSBGXleCywJCwH+QT7g7sL1frFuO1o=";
  };

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  # Upstream ships no Grok CLI / Delta IDE providers. We inject ours into the
  # unpacked dist tree and register them in the builtin provider registry.
  # The patch anchors on upstream dist formatting, so every version bump in
  # update.nu must regenerate it against the new tarball:
  #   tar xzf cli-$version.tgz && $EDITOR package/dist/core/src/providers/builtins.js
  #   diff -u --label a/... --label b/... ...
  patches = [ ./register-providers.patch ];

  postPatch = ''
    cp ${./providers/grok.js} dist/core/src/providers/grok.js
    cp ${./providers/delta.js} dist/core/src/providers/delta.js
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/obelisk
    cp -R dist package.json $out/lib/obelisk/

    makeWrapper ${nodejs}/bin/node $out/bin/obelisk \
      --add-flags $out/lib/obelisk/dist/cli/src/obelisk.js

    mkdir -p $out/share/skills
    cp -R ${skill}/skills/. $out/share/skills/

    runHook postInstall
  '';

  meta = {
    description = "Local runtime for querying coding-agent session history";
    homepage = "https://github.com/tommy0103/obelisk";
    license = lib.licenses.agpl3Only;
    sourceProvenance = with lib.sourceTypes; [ binaryBytecode ];
    platforms = lib.platforms.all;
    mainProgram = "obelisk";
  };
})
