# Mirror-first GitHub, npm, and crates.io fetchers for in-tree packages and
# Home Manager modules. Reads the shared GitHub mirror prefix list from
# ./github-mirrors.json so Nix builds and Nushell update scripts stay in sync.
# Public GitHub release, raw, archive, git fetches, registry.npmjs.org
# tarballs, and static.crates.io crates try mirrors in order before falling
# back to upstream; authenticated fetches (netrcPhase != null) and other URLs
# are left untouched.
pkgs:
let
  inherit (pkgs) lib;

  normalizePrefix = prefix: "${lib.removeSuffix "/" prefix}/";

  mirrors = map normalizePrefix (lib.importJSON ./github-mirrors.json);
  npmRegistryUpstream = "https://registry.npmjs.org/";
  npmMirrors = map normalizePrefix [
    "https://registry.npmmirror.com/"
  ];
  cratesUpstream = "https://static.crates.io/crates/";
  cratesMirrors = map normalizePrefix [
    "https://rsproxy.cn/api/v1/crates/"
  ];

  isGithubHttpUrl =
    url:
    lib.hasPrefix "https://github.com/" url
    || lib.hasPrefix "https://raw.githubusercontent.com/" url;

  isGithubGitUrl = url: lib.hasPrefix "https://github.com/" url;

  isNpmRegistryUrl = url: lib.hasPrefix npmRegistryUpstream url;

  expandUrl =
    url:
    if isGithubHttpUrl url && mirrors != [ ] then
      (map (prefix: "${prefix}${url}") mirrors) ++ [ url ]
    else if isNpmRegistryUrl url && npmMirrors != [ ] then
      let
        path = lib.removePrefix npmRegistryUpstream url;
      in
      (map (prefix: "${prefix}${path}") npmMirrors) ++ [ url ]
    else
      [ url ];

  expandUrls = urls: lib.concatMap expandUrl urls;

  fetchurl =
    lib.extendMkDerivation {
      constructDrv = pkgs.fetchurl;
      excludeDrvArgNames = [ "url" ];
      extendDrvArgs =
        _finalAttrs:
        {
          url ? "",
          urls ? [ ],
          curlOptsList ? [ ],
          netrcPhase ? null,
          passthru ? { },
          ...
        }:
        let
          rawUrls =
            if urls != [ ] && url != "" then
              throw "fetchurl requires either `url` or `urls` to be set, not both"
            else if urls != [ ] then
              urls
            else if url != "" then
              [ url ]
            else
              [ ];
          useMirrors = netrcPhase == null;
          expandedUrls = if useMirrors then expandUrls rawUrls else rawUrls;
          hasMirroredUrls = expandedUrls != rawUrls;
          hasConnectTimeout = lib.elem "--connect-timeout" curlOptsList;
        in
        {
          urls = expandedUrls;
          curlOptsList =
            lib.optionals (hasMirroredUrls && !hasConnectTimeout) [
              "--connect-timeout"
              "15"
            ]
            ++ curlOptsList;
          passthru =
            lib.optionalAttrs (url != "") {
              inherit url;
              resolvedUrl = lib.head (pkgs.fetchurl.resolveUrl url);
            }
            // passthru;
        };
    }
    // {
      inherit (pkgs.fetchurl) resolveUrl;
    };

  fetchzip = pkgs.fetchzip.override {
    inherit fetchurl;
  };

  fetchgit = {
    __functor =
      _self: args:
      (pkgs.fetchgit args).overrideAttrs (
        finalAttrs: prevAttrs:
        let
          useMirrors =
            isGithubGitUrl finalAttrs.url
            && (finalAttrs.postHook or null) == null
            && mirrors != [ ];
        in
        {
          builder =
            if useMirrors then ./fetchgit-mirror-builder.sh else prevAttrs.builder;
          githubMirrorPrefixes = if useMirrors then mirrors else [ ];
        }
      );
    inherit (pkgs.fetchgit) getRevWithTag;
  };

  fetchFromGitHub = pkgs.fetchFromGitHub.override {
    inherit fetchzip fetchgit;
  };

  isFetchCargoVendorUtil = drv: (lib.getName drv) == "fetch-cargo-vendor-util";

  # Patch fetch-cargo-vendor-util to raise CONNECT_TIMEOUT (2s trips TLS
  # handshakes on high-latency links) and try cratesMirrors before falling back
  # to static.crates.io. Every downloaded tarball is still checksum-verified
  # against Cargo.lock, and the FOD output path stays identical to upstream.
  patchFetchCargoVendorUtil =
    origUtil:
    pkgs.runCommand "fetch-cargo-vendor-util"
      {
        inherit origUtil;
        cratesUpstream = cratesUpstream;
        cratesMirrorsJson = builtins.toJSON cratesMirrors;
      }
      ''
        install -Dm755 "$origUtil/bin/fetch-cargo-vendor-util" "$out/bin/fetch-cargo-vendor-util"
        python=$(sed -n '1s/^#! *//p' "$out/bin/fetch-cargo-vendor-util")
        "$python" - "$out/bin/fetch-cargo-vendor-util" "$cratesUpstream" "$cratesMirrorsJson" <<'PY'
        import json
        import py_compile
        import sys
        import textwrap
        from pathlib import Path

        path = Path(sys.argv[1])
        upstream = sys.argv[2]
        mirrors = json.loads(sys.argv[3])
        text = path.read_text(encoding="utf-8")

        old_timeout = "CONNECT_TIMEOUT = 2  # max seconds for establishing initial connection"
        new_timeout = "CONNECT_TIMEOUT = 15  # max seconds for establishing initial connection"
        if old_timeout not in text:
            raise SystemExit("fetch-cargo-vendor-util: CONNECT_TIMEOUT line changed upstream")
        text = text.replace(old_timeout, new_timeout, 1)

        old_fn = textwrap.dedent("""\
            def download_crate_tarball(url: str, out_path: Path, expected_checksum: str) -> None:
                out_path.parent.mkdir(parents=True, exist_ok=True)

                eprint(f"Fetching {url} -> {out_path}")
                calculated_checksum = download_file_with_checksum(url, out_path)

                if calculated_checksum != expected_checksum:
                    raise Exception(f"Hash mismatch! File fetched from {url} had checksum {calculated_checksum}, expected {expected_checksum}.")""")
        if old_fn not in text:
            raise SystemExit("fetch-cargo-vendor-util: download_crate_tarball changed upstream")

        new_fn = (
            f"CRATES_UPSTREAM = {upstream!r}\n"
            f"CRATES_MIRRORS = {mirrors!r}\n\n"
            + textwrap.dedent("""\
            def download_crate_tarball(url: str, out_path: Path, expected_checksum: str) -> None:
                out_path.parent.mkdir(parents=True, exist_ok=True)

                candidates = (
                    [prefix + url.removeprefix(CRATES_UPSTREAM) for prefix in CRATES_MIRRORS] + [url]
                    if url.startswith(CRATES_UPSTREAM)
                    else [url]
                )
                last_error: Exception | None = None
                for candidate in candidates:
                    try:
                        eprint(f"Fetching {candidate} -> {out_path}")
                        calculated_checksum = download_file_with_checksum(candidate, out_path)
                        if calculated_checksum != expected_checksum:
                            raise Exception(
                                f"Hash mismatch! File fetched from {candidate} had checksum {calculated_checksum}, expected {expected_checksum}."
                            )
                        return
                    except Exception as exc:
                        last_error = exc
                        eprint(f"Warning: failed fetching {candidate}: {exc}")
                assert last_error is not None
                raise last_error""")
        )
        text = text.replace(old_fn, new_fn, 1)
        path.write_text(text, encoding="utf-8")
        py_compile.compile(str(path), doraise=True)
        PY
      '';

  wrapFetchCargoVendor =
    origFetchCargoVendor: args:
    let
      raw = origFetchCargoVendor args;
      vendorStaging = raw.vendorStaging.overrideAttrs (
        old:
        let
          inputs = old.nativeBuildInputs or [ ];
        in
        assert lib.assertMsg (lib.any isFetchCargoVendorUtil inputs)
          "fetchCargoVendor vendorStaging is missing fetch-cargo-vendor-util";
        {
          nativeBuildInputs = map (
            drv: if isFetchCargoVendorUtil drv then patchFetchCargoVendorUtil drv else drv
          ) inputs;
          cratesMirrorPrefixes = cratesMirrors;
        }
      );
    in
    raw.overrideAttrs (_: {
      inherit vendorStaging;
    });

  wrapRustPlatform =
    rp:
    rp.overrideScope (
      _final: prev: {
        fetchCargoVendor = wrapFetchCargoVendor prev.fetchCargoVendor;
      }
    );

  wrapRustPackages =
    rpSet:
    rpSet
    // {
      rustPlatform = wrapRustPlatform rpSet.rustPlatform;
    };

  mirrored = {
    inherit
      fetchurl
      fetchzip
      fetchgit
      fetchFromGitHub
      callPackage
      ;
    rustPlatform = wrapRustPlatform pkgs.rustPlatform;
    rustPackages = wrapRustPackages pkgs.rustPackages;
  };

  callPackage = lib.callPackageWith (pkgs // mirrored);
in
{
  inherit
    mirrors
    npmMirrors
    cratesMirrors
    expandUrl
    expandUrls
    fetchurl
    fetchzip
    fetchgit
    fetchFromGitHub
    wrapFetchCargoVendor
    wrapRustPlatform
    wrapRustPackages
    callPackage
    ;
}
