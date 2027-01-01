{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  gnutar,
  zstd,
}:
let
  inherit (stdenvNoCC.hostPlatform) isLinux system;
  manifests = builtins.fromJSON (builtins.readFile ./runtimes.json);
  nativePlatformArch =
    {
      x86_64-linux = "linux-x64";
      aarch64-darwin = "darwin-arm64";
    }
    .${system} or (throw "Unsupported system for Lody managed runtimes: ${system}");

  # Keep Bun single-file executables untouched by patchelf so their appended JS
  # payload stays intact; they execute via programs.nix-ld on NixOS.
  skipAutoPatchelf = [
    "claude-code"
    "grok-build"
  ];

  mkRuntime =
    name: spec:
    let
      isNodePackage = (spec.kind or null) == "node-package";
      platformArch = if isNodePackage then "node" else nativePlatformArch;
      artifact = spec.platforms.${platformArch};
      stripComponents = spec.stripComponents or 0;
      shouldPatchelf = isLinux && !isNodePackage && !(lib.elem name skipAutoPatchelf);

      metadata = {
        schemaVersion = 1;
        runtimeName = name;
        runtimeVersion = spec.version;
        inherit platformArch;
        command = artifact.cmd;
        archiveSha256 = artifact.sha256;
        archiveSize = artifact.size;
        installedAt = "1970-01-01T00:00:00.000Z";
      }
      // lib.optionalAttrs (spec ? minNodeVersion) {
        inherit (spec) minNodeVersion;
      };
    in
    stdenvNoCC.mkDerivation {
      pname = "lody-runtime-${name}";
      inherit (spec) version;

      src = fetchurl {
        url = "https://api.lody.ai/api/runtimes/${name}/${spec.version}/${platformArch}/${artifact.fileName}";
        inherit (artifact) sha256;
      };

      dontUnpack = true;
      dontConfigure = true;
      dontBuild = true;
      dontStrip = true;
      dontPatchShebangs = true;
      dontFixup = !shouldPatchelf;

      nativeBuildInputs = [
        gnutar
        zstd
      ]
      ++ lib.optionals shouldPatchelf [
        autoPatchelfHook
      ];

      buildInputs = lib.optionals shouldPatchelf [
        stdenv.cc.cc.lib
      ];

      installPhase = ''
        runHook preInstall

        mkdir -p "$out"
        tar --zstd -xf "$src" -C "$out"${
          lib.optionalString (
            stripComponents > 0
          ) " --strip-components=${toString stripComponents}"
        }

        test -e "$out/${artifact.cmd}"
        ${lib.optionalString (!isNodePackage) ''
          chmod +x "$out/${artifact.cmd}"
        ''}

        cat > "$out/metadata.json" <<'EOF'
        ${builtins.toJSON metadata}
        EOF
        : > "$out/.lody-complete"

        runHook postInstall
      '';

      passthru = {
        runtimeName = name;
        runtimeVersion = spec.version;
        inherit platformArch;
        command = artifact.cmd;
        targetRelPath = ".lody/agent-binaries/${name}/${spec.version}/${platformArch}";
      };
    };
in
lib.mapAttrs mkRuntime manifests
