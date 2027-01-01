{
  config,
  lib,
  llm-agents,
  pkgs,
  ...
}:
let
  catalog = import ./catalog.nix;
  tuicr = llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.tuicr;

  # Packaging includes every upstream skill; this list controls agent exposure.
  enabledSkills = {
    anthropic = [ "frontend-design" ];
    ast-grep = [
      "ast-grep"
      "ast-grep-outline"
    ];
    i-have-adhd = [ "i-have-adhd" ];
    improve = [ "improve" ];
    jscpd = [ "dry-refactoring" ];
    kill-ai-slop = [ "kill-ai-slop" ];
    mattpocock = [
      "grill-me"
      # grill-me delegates to grilling.
      "grilling"
      "handoff"
      "research"
      "teach"
      "code-review"
      "codebase-design"
      "writing-for-agents"
    ];
    pstack = [
      "unslop"
      "how"
      "why"
      "bro"
    ];
    sorrycc = [ "prune-tests" ];
    stop-slop = [ "stop-slop" ];
  };
  selectedSkills =
    lib.concatLists (
      lib.mapAttrsToList (
        source:
        map (name: {
          inherit name;
          path = catalog.upstreamSkillPath pkgs source name;
        })
      ) enabledSkills
    )
    ++ [
      # These skills ship with the CLIs they document.
      {
        name = "obelisk";
        path = "${pkgs.obelisk-cli}/share/skills/obelisk/obelisk";
      }
      {
        name = "tuicr";
        path = "${tuicr}/share/skills/tuicr/tuicr";
      }
      {
        name = "laned-review";
        path = ./skills/laned-review;
      }
      {
        name = "deslopify";
        path = ./skills/deslopify;
      }
    ]
    ++ lib.optional config.modules.agents.artideck.enable {
      name = "artideck";
      path = ./skills/artideck;
    };
  skillNames = map (skill: skill.name) selectedSkills;
  skillDirs = lib.concatLists (
    lib.mapAttrsToList (
      _: harness: lib.optional (harness ? skillsDir) harness.skillsDir
    ) catalog.harnesses
  );
in
{
  assertions = [
    {
      assertion =
        builtins.length skillNames == builtins.length (lib.unique skillNames);
      message = "Agent skills selected from different sources must have unique names.";
    }
  ];

  home = {
    packages = with pkgs; [
      ast-grep
      jscpd
      obelisk-cli
      tuicr
    ];
    file = builtins.listToAttrs (
      lib.concatMap (
        target:
        map (skill: {
          name = "${target}/${skill.name}";
          value.source = skill.path;
        }) selectedSkills
      ) skillDirs
    );
  };
}
