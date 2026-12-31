{
  lib,
  mylib,
  dotfilesDir,
  config,
  ...
}:
let
  mkMutable = mylib.mkMutable dotfilesDir config;

  # Match Pi's auto-discovery rules so helper directories (lib/) and dev
  # metadata (package.json, lockfiles) stay out of ~/.pi/agent/extensions/.
  isLocalExtension =
    name: type:
    if type == "regular" then
      lib.hasSuffix ".ts" name || lib.hasSuffix ".js" name
    else if type == "directory" then
      let
        dir = ./extensions + "/${name}";
      in
      builtins.pathExists (dir + "/index.ts")
      || builtins.pathExists (dir + "/index.js")
      || builtins.pathExists (dir + "/package.json")
    else
      false;

  localExtensionNames = builtins.attrNames (
    lib.filterAttrs isLocalExtension (builtins.readDir ./extensions)
  );

  localExtensions = builtins.listToAttrs (
    map (name: {
      name = ".pi/agent/extensions/${name}";
      value.source = mkMutable (./extensions + "/${name}");
    }) localExtensionNames
  );
in
{
  home.file = localExtensions // {
    ".pi/agent/themes".source = mkMutable ./themes;
  };

  # Earlier generations linked `.pi/agent/extensions` as a whole-directory
  # symlink into the repo checkout. Remove that symlink before linkGeneration
  # creates per-extension links, otherwise Home Manager follows it into the
  # checkout instead of replacing it with a real directory.
  home.activation.migratePiExtensionsDir =
    lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ]
      ''
        extDir="$HOME/.pi/agent/extensions"
        if [ -L "$extDir" ]; then
          run rm "$extDir"
        fi
      '';
}
