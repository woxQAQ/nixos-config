{
  lib,
  mylib,
  dotfilesDir,
  config,
  pi-agy,
  ...
}:
let
  cfg = config.modules.agents;
  mkMutable = mylib.mkMutable dotfilesDir config;
  hasAgy = cfg.profile == "terminal" || cfg.profile == "full";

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
  assertions = [
    {
      assertion = !(lib.elem "pi-agy" localExtensionNames);
      message = "Local Pi extension 'pi-agy' conflicts with the pi-agy flake input.";
    }
  ];

  home.file =
    localExtensions
    // lib.optionalAttrs hasAgy {
      ".pi/agent/extensions/pi-agy".source = pi-agy;
    }
    // {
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
