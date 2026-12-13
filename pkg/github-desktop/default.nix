{
  github-desktop,
  lib,
  electron,
  makeShellWrapper,
  python3,
  runCommand,
}:
/*
  Repairs two defects in the nixpkgs package that break browser sign-in and
  degrade Wayland behaviour:

  1. The OAuth callback (`x-github-desktop-dev-auth://`) is silently dropped.
     Upstream registers the scheme through a .desktop entry, so the URL arrives
     as a plain argv element, but the released 3.6.x main process only reads
     `--cli-open`/`--cli-clone`; `app.on('open-url')` is macOS-only because
     Electron never emits it on Linux. The Linux branch landed upstream after
     3.6.12-beta2 and is not in a release yet.

  2. `makeWrapper` expands to a C wrapper that does not evaluate `--add-flags`
     through a shell, leaving the `${NIXOS_OZONE_WL:+...}` snippet verbatim in
     argv. The nested expansion therefore never happens and
     `--ozone-platform-hint` / `--enable-wayland-ime` never apply.
     `makeShellWrapper` emits a shell launcher where the same snippet expands
     per launch.

  Implemented as a post-build wrapper over the cached upstream package rather
  than `overrideAttrs`, so nixpkgs updates reuse the binary cache instead of
  fetching the ~1 GiB Yarn cache and rebuilding Electron assets from source.

  The main.js edit is skipped when upstream already carries the fix, so this
  wrapper degrades to just the shell launcher once nixpkgs catches up.
*/
runCommand "github-desktop-${github-desktop.version}"
  {
    nativeBuildInputs = [
      makeShellWrapper
      python3
    ];
    inherit (github-desktop)
      pname
      version
      meta
      passthru
      ;
  }
  ''
    mkdir -p $out/share/github-desktop/resources/app

    ln -s ${github-desktop}/share/applications $out/share/applications
    ln -s ${github-desktop}/share/icons $out/share/icons

    shopt -s dotglob nullglob
    for item in ${github-desktop}/share/github-desktop/resources/*; do
      name="$(basename "$item")"
      if [ "$name" != "app" ]; then
        ln -s "$item" "$out/share/github-desktop/resources/$name"
      fi
    done

    for item in ${github-desktop}/share/github-desktop/resources/app/*; do
      name="$(basename "$item")"
      if [ "$name" != "main.js" ]; then
        ln -s "$item" "$out/share/github-desktop/resources/app/$name"
      fi
    done

    # Sign-in cannot complete until the Linux protocol branch exists.
    cp ${github-desktop}/share/github-desktop/resources/app/main.js \
      $out/share/github-desktop/resources/app/main.js
    chmod u+w $out/share/github-desktop/resources/app/main.js
    python3 ${./patch-linux-protocol.py} $out/share/github-desktop/resources/app/main.js
    chmod u-w $out/share/github-desktop/resources/app/main.js

    makeShellWrapper ${lib.getExe electron} $out/bin/github-desktop \
      --add-flag $out/share/github-desktop/resources/app \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --inherit-argv0
  ''
