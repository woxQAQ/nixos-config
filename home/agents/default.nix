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
  catalog = import ./catalog.nix;
  cfg = config.modules.agents;
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  isLinux = pkgs.stdenv.hostPlatform.isLinux;

  # Base agent installed on every host importing home/agents, plus host-selected CLIs.
  cliPackageNames = lib.unique ([ "pi" ] ++ cfg.cli);

  # Expose enabled CLI agents that t3code supports as provider backends.
  t3codeProviders = lib.filter (name: lib.elem name cliPackageNames) [
    "claude-code"
    "grok"
    "pi"
  ];

  desktopPackages = {
    antigravity-hub = [ agents.antigravity-hub ];
    bb-desktop = [ pkgs.bb-desktop ];
    # delta-bin only ships Linux binaries (pkg/delta-bin), so Delta stays
    # unavailable on Darwin even when listed by a shared desktop preset.
    delta = lib.optional isLinux pkgs.delta-bin;
    lody = [ pkgs.lody ];
    orca = [ agents.orca ];
    t3code = [
      (agents.t3code-desktop.override {
        t3code = agents.t3code.override {
          providerPackages = map (name: agents.${name}) t3codeProviders;
        };
      })
    ];
  };

  hasDelta = isLinux && lib.elem "delta" cfg.desktop;
  hasLody = lib.elem "lody" cfg.desktop;

  lodyManagedRuntimeFiles = lib.optionalAttrs hasLody (
    lib.mapAttrs' (
      _: runtime:
      lib.nameValuePair runtime.targetRelPath {
        source = runtime;
      }
    ) pkgs.lody.managedRuntimes
  );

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

      For any project that is not nixos configuration, the nix code MUST be organized like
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

  harnessInstructionFiles = builtins.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        _: harness:
        lib.optional (harness ? instructions) {
          name = harness.instructions.path;
          value.text =
            if harness.instructions.codemode or false then
              mkAgentInstructions { codemode = true; }
            else
              defaultInstructions;
        }
      ) catalog.harnesses
    )
  );
in
{
  imports = [
    ./artideck
    ./skills.nix
    ./options.nix
    ./pi
    ./tuicr
  ];

  home = {
    packages =
      (map (name: agents.${name}) cliPackageNames)
      ++ [
        # Keep tools required by the global agent instructions available.
        pkgs.uv
        pkgs.pnpm
        pkgs.devenv
        agents.rtk
      ]
      ++ lib.concatMap (name: desktopPackages.${name}) cfg.desktop
      ++ cfg.extraPackages;

    file = harnessInstructionFiles // lodyManagedRuntimeFiles;
  };

  xdg.configFile = lib.optionalAttrs hasDelta {
    "delta/AGENTS.md".text = defaultInstructions;
  };
}
