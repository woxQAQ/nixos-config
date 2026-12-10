{
  lib,
  python3Packages,
  fetchFromGitHub,
  appstream,
  cmake,
  desktop-file-utils,
  glib,
  gobject-introspection,
  meson,
  ninja,
  pkg-config,
  wayland-scanner,
  wrapGAppsHook4,
  bash,
  bindfs,
  dbus,
  android-tools,
  e2fsprogs,
  fakeroot,
  fuse,
  gtk4,
  hidapi,
  libadwaita,
  libdrm,
  libevdev,
  libgudev,
  librsvg,
  libshumate,
  libxkbcommon,
  libxml2,
  pixman,
  systemd,
  vte-gtk4,
  wayland,
  wayland-protocols,
  wlroots,
  unzip,
  nix-update-script,
}:

let
  version = "0.3.2";

  src = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "waydroid-helper";
    tag = "v${version}";
    hash = "sha256-0R4Xs9oWvnmoS6/qn4HWGWpditDha7JefbO/6IllKUs=";
  };

  subprojects = import ./subprojects.nix { inherit fetchFromGitHub; };
in
python3Packages.buildPythonApplication {
  pname = "waydroid-helper";
  inherit version src;
  pyproject = false; # uses meson

  postPatch = ''
    substituteInPlace dbus/meson.build \
      --replace-fail "dbus_policy_dir," "'$out/share/dbus-1/system.d'," \
      --replace-fail "dbus_service_dir," "'$out/share/dbus-1/system-services',"
    substituteInPlace systemd/meson.build \
      --replace-fail ": systemd_system_unit_dir" ": '$out/lib/systemd/system'" \
      --replace-fail ": systemd_user_unit_dir" ": '$out/lib/systemd/user'"
    substituteInPlace systemd/{system/waydroid-mount,user/waydroid-monitor}.service \
      --replace-fail "/usr/bin/waydroid-helper" "$out/bin/waydroid-helper"

    # Fail fast when upstream bumps a wrapped subproject revision, then stage the
    # pre-fetched sources for offline meson builds.
    grep -Fxq "revision = ${subprojects.casilda.rev}" subprojects/casilda.wrap
    grep -Fxq "revision = ${subprojects.libmanette.rev}" subprojects/libmanette.wrap
    cp -r ${subprojects.casilda} subprojects/casilda
    cp -r ${subprojects.libmanette} subprojects/libmanette
    chmod -R u+w subprojects/casilda subprojects/libmanette
  '';

  mesonFlags = [
    (lib.mesonEnable "embedded_window" true)
    (lib.mesonEnable "gamepad" true)
  ];

  nativeBuildInputs = [
    appstream
    cmake
    desktop-file-utils
    glib
    gobject-introspection
    meson
    ninja
    pkg-config
    wayland-scanner
    wrapGAppsHook4
  ];

  buildInputs = [
    bash
    dbus
    gtk4
    hidapi
    libadwaita
    libdrm
    libevdev
    libgudev
    librsvg
    libshumate
    libxkbcommon
    libxml2
    pixman
    systemd
    vte-gtk4
    wayland
    wayland-protocols
    wlroots
  ];

  dontUseCmakeConfigure = true;

  dependencies = with python3Packages; [
    aiofiles
    dbus-python
    httpx
    pycairo
    pygobject3
    pyyaml
    pywayland
  ];

  dontWrapGApps = true;

  preFixup = ''
    makeWrapperArgs+=(
      "''${gappsWrapperArgs[@]}"
      --prefix PATH : ${
        lib.makeBinPath [
          android-tools
          bindfs
          e2fsprogs
          fakeroot
          fuse
          unzip
        ]
      }
    )
  '';

  postInstallCheck = ''
    mesonCheckPhase
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    changelog = "https://github.com/waydroid-helper/waydroid-helper/releases/tag/${src.tag}";
    description = "User-friendly way to configure Waydroid and install extensions, including Magisk and ARM translation";
    homepage = "https://github.com/waydroid-helper/waydroid-helper";
    license = with lib.licenses; [ gpl3Plus ];
    mainProgram = "waydroid-helper";
    maintainers = [ ];
    platforms = lib.platforms.linux;
  };
}
