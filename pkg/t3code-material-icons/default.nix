{
  lib,
  stdenvNoCC,
  fetchurl,
  nodejs,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "t3code-material-icons";
  version = "5.41.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/material-icon-theme/-/material-icon-theme-${finalAttrs.version}.tgz";
    hash = "sha256-TOob0UY3pGXAHB3MEf/fK5U95z4w1eMhXD6CjgIYv28=";
  };

  nativeBuildInputs = [ nodejs ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    shareDir="$out/share/t3code-material-icons"
    mkdir -p "$shareDir/icons"
    cp -a icons/. "$shareDir/icons/"
    install -Dm444 ${./nushell.svg} "$shareDir/icons/nushell.svg"
    install -Dm444 LICENSE "$out/share/licenses/t3code-material-icons/LICENSE"

    node ${./build-manifest.mjs} \
      dist/material-icons.json \
      "$shareDir/icons" \
      "$shareDir/manifest.json"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    shareDir="$out/share/t3code-material-icons"
    test -f "$shareDir/icons/nix.svg"
    test -f "$shareDir/icons/nushell.svg"
    test -f "$shareDir/icons/folder.svg"
    test -f "$shareDir/icons/folder-open.svg"
    node -e '
      const m = require(process.argv[1]);
      if (m.fileExtensions.nix !== "nix") throw new Error("nix icon missing");
      if (m.fileExtensions.nu !== "nushell") throw new Error("nu icon missing");
      if (m.defaultFolder !== "folder" || m.defaultFolderExpanded !== "folder-open") {
        throw new Error("default folder icons missing");
      }
    ' "$shareDir/manifest.json"
    runHook postInstallCheck
  '';

  passthru = {
    patchT3Code =
      t3code-unwrapped:
      t3code-unwrapped.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          mkdir -p apps/web/public/material-icons
          cp -r ${finalAttrs.finalPackage}/share/t3code-material-icons/icons/. apps/web/public/material-icons/
          cp ${finalAttrs.finalPackage}/share/t3code-material-icons/manifest.json apps/web/src/material-icon-manifest.json
          node ${./patch-t3code.mjs} --source
        '';
        preBuild = (old.preBuild or "") + ''
          node ${./patch-t3code.mjs} --node-modules
        '';
      });
  };

  meta = {
    description = "Material Design file and folder icon assets and T3 Code patcher (with Nix and Nushell support)";
    homepage = "https://github.com/material-extensions/vscode-material-icon-theme";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
})
