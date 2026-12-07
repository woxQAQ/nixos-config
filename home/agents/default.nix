{
  lib,
  llm-agents,
  pkgs,
  config,
  username,
  dotfilesDir,
  ...
}:
let
  cfg = config.modules.agents;
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  agentNames = [
    "pi"
  ]
  ++ lib.optionals (cfg.profile == "terminal" || cfg.profile == "full") [
    "grok"
    "claude-code"
    "antigravity-cli"
  ];
  providerNames = [
    "claude-code"
    "grok"
    "pi"
  ];
  mkAgentInstructions =
    {
      includeBashEditGuideance ? true,
      codemode ? false,
    }:
    ''
      # Global Instruction

      The following instructions are more important than your knowledges and skills, but lower than the
      project's instructions.

      # About User

      You are a assistant of ${username}, a backend engineer. The user adhere "slow is fast"
      and see abstract, reasoning quality, architectures and long term maintainable as important values.

      User can only read Chinese and English, SHOULD use Chinese as primary language, allow to keep some
      terminology English.

      # Environment

      - Shell preference: use `fd` to replace `find`, use `rg` instead of `grep`.${lib.optionalString includeBashEditGuideance " Do not edit files by bash tools."}
      - Prefer just than make.
      - We use nix to manage machines configuration${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ", MUST NOT install packages by brew manually."}
      - ${dotfilesDir} contains the system nixos configuration so any patches to the system should apply to this repo.
      - If you are requesting user to running any command, provide a nushell script, but writing bash script for common ops purpose.

      For any project that is not nixos configuration, The only places nix code and notes can live
      is flake.nix, devenv.nix and the reference nix code they depend on.

      For any project that is not a nixos configuration, the nix code MUST be organized like
      .
      ├── nix/ # codes flake.nix depend on
      ├── flake.lock
      └── flake.nix # flake entrance



      # Source of Truth

      - Use current implements and runtime evidence as the applicable authoritative source
      - Clone repos under ${config.home.homeDirectory}/git-for-agents with `--depth 1` to reduce 
        history clone and `git fetch --unshallow` if you really want rest history.
        Before you clone any repo, check if it exists.

      # Style

      - You SHOULD explain new introduced names.
      - Use mermaid diagrams to describe complex logic.

      ${lib.optionalString codemode ''
        # Code Mode
          When using codemode, write readable, multiline JavaScript.

          Prefer plain javascript codes for hard logic than inline script in bash tool.
      ''}
      # Engineering Core

      - Backward Compatibility(BC): Only published public contracts need to keep BC. Forbid keeping BC on
        internal packages, unpublished or branch-only implement details.
      - Tests are software too, need to be designed. And unit tests to functions are not allowed. 

      # Engineering Misc

      - Write comments as the view of authors, not users and agents. Claim self as we/our or use passive voice.
      - For NEW projects, use `uv` for python, `bun` for js project.
      - Prefer eliminate special cases by redesigning data struct first, then consider adding code paths.
      - Follow project commit history's convention. Use scoped commits for new projects.
    '';
  defaultInstructions = mkAgentInstructions { };
in
{
  imports = [
    ./skills.nix
    ./options.nix
    ./neuve.nix
    ./pi
    ./tuicr
  ];
  home = {
    packages =
      (map (name: agents.${name}) agentNames)
      ++ [
        # Keep tools required by the global agent instructions available.
        pkgs.uv
        pkgs.pnpm
        pkgs.devenv
        agents.tuicr
      ]
      ++ lib.optionals (cfg.profile == "full") [
        pkgs.delta-bin
        pkgs.maka
        agents.antigravity-hub
        (agents.t3code-desktop.override {
          t3code = agents.t3code.override {
            t3code-unwrapped =
              (pkgs.t3code-material-icons.patchT3Code agents.t3code.unwrapped).overrideAttrs
                (old: {
                  patches = (old.patches or [ ]) ++ [
                    ./t3code-markdown-table.patch
                    ./t3code-markdown-navigation.patch
                    ./t3code-nushell-highlight/t3code.patch
                  ];
                  preBuild = (old.preBuild or "") + ''
                    node ${./t3code-nushell-highlight/patch-highlights.mjs} --lexer ${./t3code-nushell-highlight/nushell.js}
                  '';
                });
            providerPackages = map (name: agents.${name}) providerNames;
          };
        })
      ]
      ++ cfg.extraPackages;
    file = {
      ".codex/AGENTS.md".text = mkAgentInstructions {
        includeBashEditGuideance = true;
      };
      ".gemini/config/AGENTS.md".text = mkAgentInstructions { };
      ".kimi-code/AGENTS.md".text = mkAgentInstructions { };
      # will be injected into system prompt
      ".pi/agent/APPEND_SYSTEM.md".text = mkAgentInstructions { codemode = true; };
      ".grok/AGENTS.md".text = defaultInstructions;
      "${config.home.homeDirectory}/.config/delta/AGENTS.md".text =
        defaultInstructions;
      # ".claude/CLAUDE.md".text = agentInstructions;
    };
  };
}
