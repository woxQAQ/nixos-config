{
  lib,
  fetchFromGitHub,
  flutter350,
  glib,
  sqlite,
  gtk3,
  keybinder3,
  libayatana-appindicator,
  pkg-config,
  buildGoModule,
  go_1_27,
  runCommand,
  rustPackages_1_100,
  writeShellScriptBin,
  cmake,
  gitMinimal,
  perl,
  stdenv,
  makeDesktopItem,
  copyDesktopItems,
  autoPatchelfHook,
}:

let
  pname = "flclash";
  version = "0.9.6";
  inherit (rustPackages_1_100) rustPlatform cargo rustc;

  src = fetchFromGitHub {
    owner = "concord-net";
    repo = "FlClash";
    tag = "v${version}";
    preFetch = ''
      export GIT_CONFIG_COUNT=1
      export GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf
      export GIT_CONFIG_VALUE_0=git@github.com:
    '';
    hash = "sha256-B7ysVdmzs66Tk16/8LoN5KtKIaG+mVHuAS6Y/hTXQhA=";
    fetchSubmodules = true;
  };

  # The in-tree plugins (wifi_ssid, tray, ...) declare SwiftPM-only darwin
  # entries, and flutter_tools aborts plugin injection for them even when
  # building for linux. Path dependencies are resolved from the source tree
  # itself (not the build directory), so postPatch cannot fix this; patch
  # the source instead. Only linux is built here, so dropping the ios/macos
  # entries from the plugin pubspecs is safe.
  srcPatched = runCommand "flclash-${version}-src-patched" { } ''
    cp -r ${src} $out
    chmod -R u+w $out
    for f in "$out"/plugins/*/pubspec.yaml; do
      awk '
        /^      (ios|macos):/ { skip = 1; next }
        skip && /^ {0,6}[^ ]/ { skip = 0 }
        !skip { print }
      ' "$f" > "$f.tmp"
      mv "$f.tmp" "$f"
    done

    # Use the Nix-built Core/Helper and system SQLite in the offline build.
    substituteInPlace $out/pubspec.yaml \
      --replace-fail $'    setup:\n      build_assets: true' \
        $'    setup:\n      build_assets: false\n    sqlite3:\n      source: system'

    # `final` on named parameters exceeds the package's language version
    # (pubspec sdk floor is 3.10); drop the modifier.
    sed -i 's/final VoidCallback? onPressed,/VoidCallback? onPressed,/' \
      $out/lib/views/profiles/custom/groups.dart \
      $out/lib/views/profiles/custom/rules.dart
  '';

  meta = {
    description = "Proxy client based on Concord, simple and easy to use";
    homepage = "https://github.com/concord-net/FlClash";
    license = with lib.licenses; [ gpl3Plus ];
    maintainers = [ ];
  };

  # Vendored crates for the rust_api plugin's native-assets build hook.
  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit pname version src;
    cargoRoot = "plugins/rust_api/rust";
    hash = "sha256-iF5+azB7pNnuaK3ZvollWsU6PEfkEo0RUTn+eq1gH6c=";
  };

  # Upstream's setup build hook also builds FlClashHelperService: a Rust
  # binary that embeds the Core's sha256 to verify it at runtime.
  helperCargoDeps = rustPlatform.fetchCargoVendor {
    inherit pname version src;
    cargoRoot = "services/helper";
    hash = "sha256-UVSdSOK8+Yfttp7OK1IXB8XuMyx3+HdhOXBdlz6nffs=";
  };

  helper = rustPlatform.buildRustPackage {
    pname = "flclash-helper";
    inherit version src meta;

    sourceRoot = "source/services/helper";

    cargoDeps = helperCargoDeps;

    env.CORE_NAME = "FlClashCore";

    preBuild = ''
      export CORE_SHA256="$(sha256sum ${core}/bin/FlClashCore | cut -d ' ' -f 1)"
    '';

    postInstall = ''
      mv $out/bin/helper $out/bin/FlClashHelperService
    '';

    doCheck = false;
  };

  # native_toolchain_rust drives cargo exclusively through rustup. The shim
  # forwards `rustup run <channel> <cmd>` to the nix-provided toolchain.
  rustupShim = writeShellScriptBin "rustup" ''
    case "$1" in
      show)
        echo "${rustc.version}-${stdenv.hostPlatform.rust.rustcTarget} (default)"
        ;;
      run)
        shift 2
        exec "$@"
        ;;
      *)
        echo "rustup shim: unsupported command: $*" >&2
        exit 1
        ;;
    esac
  '';

  # Concord loads the Tailscale library beside its executable. Build it
  # separately so Go dependencies can be vendored before the offline build.
  tsnet = (buildGoModule.override { go = go_1_27; }) {
    pname = "flclash-tsnet";
    inherit version src;
    modRoot = "concord/crates/tsnet/go";
    vendorHash = "sha256-2W893GAgI+5rIuS+hetBhY9vzkMVoRgl67eAbywpE00=";

    buildPhase = ''
      runHook preBuild
      go build -buildmode=c-shared -buildvcs=false -ldflags="-s -w -buildid=" \
        -tags="$(paste -sd, omit-tags.txt)" -o libconcord_tsnet.so .
      runHook postBuild
    '';

    doCheck = false;

    installPhase = ''
      install -Dm755 libconcord_tsnet.so $out/lib/libconcord_tsnet.so
    '';
  };

  coreCargoDeps = rustPlatform.fetchCargoVendor {
    inherit pname version src;
    cargoRoot = "concord";
    hash = "sha256-3ZfAajPjzuE/MSh6f+NmDbclInLVYMdppEs8oF7A1B8=";
  };

  core = rustPlatform.buildRustPackage {
    pname = "flclash-core";
    inherit version src meta;
    sourceRoot = "source/concord";
    cargoDeps = coreCargoDeps;
    cargoBuildFlags = [
      "-p"
      "concord-desktop"
    ];
    nativeBuildInputs = [
      cmake
      gitMinimal
      perl
      rustPlatform.bindgenHook
    ];
    dontUseCmakeConfigure = true;

    preBuild = ''
      # Build AWS-LC with Concord's .cargo/config.toml settings.
      unset AWS_LC_SYS_USE_SYSTEM
      export CONCORD_TSNET_SHA256="$(sha256sum ${tsnet}/lib/libconcord_tsnet.so | cut -d ' ' -f 1)"
    '';

    postInstall = ''
      mv $out/bin/concord $out/bin/FlClashCore
    '';

    doCheck = false;
  };

  # Keep the SDK used for Dart package resolution on Linux too, otherwise
  # the Flutter builder also downloads the Android and web engines.
  buildFlutterApplication = flutter350.buildFlutterApplication.override {
    flutter = flutter350.override {
      supportedTargetFlutterPlatforms = [
        "universal"
        "linux"
      ];
    };
  };
in
buildFlutterApplication {
  inherit pname version;
  src = srcPatched;

  pubspecLock = lib.importJSON ./pubspec.lock.json;

  # The sqlcipher_flutter_libs 0.7.0+eol / sqlite3_flutter_libs 0.6.0+eol
  # stubs on pub.dev ship only Dart sources without linux/CMakeLists.txt,
  # which the nixpkgs source builders expect to patch. Nothing native to
  # build — pass through.
  customSourceBuilders = {
    # The default builder also fetches SQLCipher, which FlClash doesn't use.
    sqlite3 = { src, ... }: src;
    sqlcipher_flutter_libs = { src, ... }: src;
    sqlite3_flutter_libs = { src, ... }: src;
  };

  runtimeDependencies = [ sqlite ];

  gitHashes = lib.importJSON ./git-hashes.json;

  nativeBuildInputs = [
    copyDesktopItems
    autoPatchelfHook
    # For the rust_api plugin's native-assets build hook.
    cargo
    rustc
    rustupShim
    # rust_api 0.9.4 links glib/gtk via *-sys crates whose build scripts
    # probe pkg-config.
    pkg-config
  ];

  buildInputs = [
    glib
    gtk3
    keybinder3
    libayatana-appindicator
  ];

  flutterBuildFlags = [ "--dart-define=APP_ENV=stable" ];

  # Flutter 3.50 keeps the Wayland subsurface's initial buffer scale when the
  # window changes monitors. Prefer XWayland until flutter/flutter#196476 is fixed.
  extraWrapProgramArgs = [
    "--set"
    "GDK_BACKEND"
    "x11,wayland"
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "flclash";
      exec = "FlClash %U";
      icon = "flclash";
      # Wayland app_id is the upstream APPLICATION_ID (linux/CMakeLists.txt).
      # Without this, docks fall back to fuzzy token matching and misattribute
      # the window to clash-verge via the shared "clash" token.
      startupWMClass = "com.follow.clash";
      genericName = "FlClash";
      desktopName = "FlClash";
      categories = [ "Network" ];
      keywords = [
        "FlClash"
        "Clash"
        "Concord"
        "Proxy"
      ];
    })
  ];

  preBuild = ''
    # CMake reads the artifact set named by current for FLUTTER_TARGET_PLATFORM.
    artifacts=libclash/linux-${
      if stdenv.hostPlatform.isAarch64 then "arm64" else "x64"
    }
    mkdir -p "$artifacts/bundle"
    echo bundle > "$artifacts/current"
    cp ${core}/bin/FlClashCore ${helper}/bin/FlClashHelperService \
      ${tsnet}/lib/libconcord_tsnet.so "$artifacts/bundle/"
    printf '{"coreSha256":"%s","files":["FlClashCore","FlClashHelperService","libconcord_tsnet.so","manifest.json"]}\n' \
      "$(sha256sum ${core}/bin/FlClashCore | cut -d ' ' -f 1)" \
      > "$artifacts/bundle/manifest.json"

    # Offline cargo setup for the rust_api native-assets hook.
    # hooks_runner (pinned by flutter_tools) spawns hooks with a whitelist
    # environment that drops PKG_CONFIG_PATH, so inject it through cargo's
    # [env] table instead; $HOME survives the whitelist.
    mkdir -p "$HOME/.cargo"
    cat > "$HOME/.cargo/config.toml" <<EOF
    [source.crates-io]
    replace-with = "vendored-sources"
    [source.vendored-sources]
    directory = "${cargoDeps}/source-registry-0"
    [env]
    PKG_CONFIG_PATH = { value = "$PKG_CONFIG_PATH", force = true }
    EOF
    export CARGO_NET_OFFLINE=true
  '';

  postInstall = ''
    install -D --mode=0644 assets/images/icon.png $out/share/pixmaps/flclash.png

    # The generic installPhase symlinks every top-level bundle file into
    # bin/, and dartFixupHook refuses to wrap non-executables.
    rm -f $out/bin/manifest.json $out/bin/libconcord_tsnet.so
  '';

  # The Helper pins the Core's bytes and the Core pins libconcord_tsnet.so.
  # Only patch Flutter's executable and plugin libraries.
  dontAutoPatchelf = true;
  postFixup = ''
    bundle=$out/app/flclash
    autoPatchelf "$bundle/FlClash" "$bundle/lib"

    # Dart FFI resolves librust_api.so relative to the calling library.
    patchelf --add-rpath '$ORIGIN' "$bundle/lib/libflutter_linux_gtk.so"
    patchelf --add-rpath '$ORIGIN' "$bundle/lib/libapp.so"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    cmp ${core}/bin/FlClashCore $out/app/flclash/FlClashCore
    cmp ${tsnet}/lib/libconcord_tsnet.so $out/app/flclash/libconcord_tsnet.so
  '';

  passthru = {
    inherit
      core
      coreCargoDeps
      tsnet
      cargoDeps
      helper
      helperCargoDeps
      ;
  };

  meta = meta // {
    mainProgram = "FlClash";
    platforms = lib.platforms.linux;
  };
}
