# Prebuilt AltServer-Linux from Ben-Diehlci's fork, extracted from its published
# container image on GHCR. Upstream publishes neither GitHub Releases nor tags;
# Actions artifacts require authentication and expire after 90 days, whereas the
# GHCR image is public and tagged immutably by commit SHA and manifest digest.
# We repackage the prebuilt binaries instead of compiling the C++ sources and
# their submodules.
{
  lib,
  stdenv,
  dockerTools,
  makeWrapper,
  autoPatchelfHook,
  jq,
  python3,
  avahi-compat,
}:
let
  # nixpkgs' default avahi package builds without the Bonjour compatibility
  # library (libdns_sd); avahi-compat enables it and ships prebuilt from Hydra.
  bonjourBinPath = lib.makeBinPath [
    python3
    avahi-compat
  ];
  bonjourLibraryPath = lib.makeLibraryPath [ avahi-compat ];
in
stdenv.mkDerivation {
  pname = "altserver-linux";
  # Upstream has no release tags; use the commit date of the pinned image.
  version = "0-unstable-2026-12-14";

  src = dockerTools.pullImage {
    imageName = "ghcr.io/ben-diehlci/altserver-linux";
    # Branch `new` at commit 81a4f8d33f09174f651553f2e4fbb7c7571aa7ec (linux/amd64).
    imageDigest = "sha256:44cb17c4d16635bf780e7a41555cb558772c208defd79a229d9535263d4386d9";
    sha256 = "sha256-oosDlu1ahXsMIQM9n4vKMKZ2pg5H/EFWtqzvsmtcp2Q=";
    os = "linux";
    arch = "amd64";
    finalImageTag = "81a4f8d33f09174f651553f2e4fbb7c7571aa7ec";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    jq
    makeWrapper
  ];

  # netmuxd is dynamically linked against glibc and libgcc_s; AltServer is a
  # fully static binary and needs no ELF patching. python3 is a host runtime
  # dependency (both fetch-altstore and AltServer's mDNS helper run it).
  buildInputs = [
    python3
    stdenv.cc.cc.lib
  ];

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    # `src` is a docker-archive tarball: an outer tar holding manifest.json and
    # one tar per filesystem layer. `rootfs` is the merged container filesystem
    # obtained by applying those layers in order. Skip ./dev so unprivileged
    # sandbox builds do not try to mknod device nodes from the Debian base layer.
    mkdir archive rootfs
    tar -xf "$src" -C archive
    for layer in $(jq -r '.[0].Layers[]' archive/manifest.json); do
      tar -xf "archive/$layer" -C rootfs \
        --exclude='./dev' --exclude='dev' --warning=no-unknown-keyword
    done

    mkdir -p $out/bin $out/libexec/altserver-linux

    # AltServer is linked -static and cannot dlopen Bonjour itself. It forks
    # `python3` from PATH, which loads libdns_sd.so.1 via ctypes and shells out
    # to `avahi-browse` for its mDNS watchdog, so both belong on PATH and
    # libdns_sd's directory on LD_LIBRARY_PATH.
    install -m755 rootfs/usr/local/bin/AltServer \
      $out/libexec/altserver-linux/AltServer
    makeWrapper $out/libexec/altserver-linux/AltServer $out/bin/AltServer \
      --prefix PATH : "${bonjourBinPath}" \
      --prefix LD_LIBRARY_PATH : "${bonjourLibraryPath}"

    install -m755 rootfs/usr/local/bin/netmuxd $out/bin/netmuxd

    # Pure-stdlib script; stdenv's patchShebangs points its python3 shebang at
    # the store path because python3 is in buildInputs (HOST_PATH).
    install -m755 rootfs/usr/local/bin/fetch-altstore $out/bin/fetch-altstore

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    $out/bin/AltServer --help | grep -F "AltServer-Linux"
    $out/bin/netmuxd --about
    $out/bin/fetch-altstore --help >/dev/null

    # Exercise the exact environment the wrapper hands to the python3 Bonjour
    # helper: ctypes loading libdns_sd.so.1 and finding avahi-browse.
    PATH="${bonjourBinPath}:$PATH" LD_LIBRARY_PATH="${bonjourLibraryPath}" \
      python3 -c 'import shutil; from ctypes import CDLL; CDLL("libdns_sd.so.1"); assert shutil.which("avahi-browse")'

    runHook postInstallCheck
  '';

  # Bump imageDigest, finalImageTag, and sha256 together (skopeo pulls by the
  # immutable digest, so tag movement on latest cannot break reproducibility).
  passthru.updateScript = [ "manual" ];

  meta = {
    description = "AltServer on Linux with working Apple sign-in and wireless refresh";
    homepage = "https://github.com/Ben-Diehlci/altserver-linux";
    license = lib.licenses.agpl3Plus;
    mainProgram = "AltServer";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
