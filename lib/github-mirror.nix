# Mirror-first GitHub and npm registry fetchers for in-tree packages and Home
# Manager modules. Reads the shared GitHub mirror prefix list from
# ./github-mirrors.json so Nix builds and Nushell update scripts stay in sync.
# Public GitHub release, raw, archive, git fetches, and registry.npmjs.org
# tarballs try mirrors in order before falling back to upstream; authenticated
# fetches (netrcPhase != null) and other URLs are left untouched.
pkgs:
let
  inherit (pkgs) lib;

  normalizePrefix = prefix: "${lib.removeSuffix "/" prefix}/";

  mirrors = map normalizePrefix (lib.importJSON ./github-mirrors.json);
  npmRegistryUpstream = "https://registry.npmjs.org/";
  npmMirrors = map normalizePrefix [
    "https://registry.npmmirror.com/"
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

  mirrored = {
    inherit
      fetchurl
      fetchzip
      fetchgit
      fetchFromGitHub
      callPackage
      ;
  };

  callPackage = lib.callPackageWith (pkgs // mirrored);
in
{
  inherit
    mirrors
    npmMirrors
    expandUrl
    expandUrls
    fetchurl
    fetchzip
    fetchgit
    fetchFromGitHub
    callPackage
    ;
}
