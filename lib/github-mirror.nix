# Mirror-first GitHub fetchers for in-tree packages and Home Manager modules.
# Reads the shared mirror prefix list from ./github-mirrors.json so Nix builds
# and Nushell update scripts stay in sync. Public GitHub release, raw, archive,
# and git fetches try each mirror in order before falling back to upstream
# github.com; authenticated fetches (netrcPhase != null) and non-GitHub URLs
# are left untouched.
pkgs:
let
  inherit (pkgs) lib;

  normalizePrefix = prefix: "${lib.removeSuffix "/" prefix}/";

  mirrors = map normalizePrefix (lib.importJSON ./github-mirrors.json);

  isGithubHttpUrl =
    url:
    lib.hasPrefix "https://github.com/" url
    || lib.hasPrefix "https://raw.githubusercontent.com/" url;

  isGithubGitUrl = url: lib.hasPrefix "https://github.com/" url;

  expandUrl =
    url:
    if isGithubHttpUrl url && mirrors != [ ] then
      (map (prefix: "${prefix}${url}") mirrors) ++ [ url ]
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
    expandUrl
    expandUrls
    fetchurl
    fetchzip
    fetchgit
    fetchFromGitHub
    callPackage
    ;
}
