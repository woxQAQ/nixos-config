# Prebuilt release binary of agent-sh/computer-use-linux: an MCP server and
# CLI that gives agents structured Linux desktop control (AT-SPI trees,
# screenshots, compositor-aware window targeting, input synthesis). The
# upstream release binaries are dynamically linked against glibc, so we patch
# their ELF interpreter and rpath with autoPatchelfHook rather than relying on
# nix-ld.
{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
}:
let
  # nixpkgs system -> upstream release asset target triple.
  targets = {
    x86_64-linux = {
      triple = "x86_64-unknown-linux-gnu";
      hash = "sha256-HK6YOawwIQ4w36Cej9V5iGHWEl9uIjVwE76G3qP60cw=";
    };
    aarch64-linux = {
      triple = "aarch64-unknown-linux-gnu";
      hash = "sha256-NfuQBit8WJa5xvRlAuCMcjZj0qcVcBmdXLXM7jEYOEU=";
    };
  };

  version = "0.7.66";
  target =
    targets.${stdenvNoCC.hostPlatform.system}
      or (throw "computer-use-linux: unsupported system ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "computer-use-linux";
  inherit version;

  src = fetchurl {
    url = "https://github.com/agent-sh/computer-use-linux/releases/download/v${version}/computer-use-linux-${target.triple}";
    inherit (target) hash;
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/computer-use-linux
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/computer-use-linux --help >/dev/null
    runHook postInstallCheck
  '';

  # Upstream publishes a sibling .sha256 per asset; bump version and both
  # hashes together (convert with `nix hash convert --to sri --hash-algo sha256`).
  passthru.updateScript = [ "manual" ];

  meta = {
    description = "Native Linux desktop control for AI agents over MCP, Pi native tools, and CLI";
    homepage = "https://github.com/agent-sh/computer-use-linux";
    license = lib.licenses.mit;
    mainProgram = "computer-use-linux";
    platforms = lib.platforms.linux;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
