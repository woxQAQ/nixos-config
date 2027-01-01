# Internal single source of truth for agent package names, harness dotfile
# locations, and upstream skill paths shared across home/agents/*.nix.
{
  cliNames = [
    "antigravity-cli"
    "claude-code"
    "codebuddy-code"
    "grok"
  ];

  desktopNames = [
    "antigravity-hub"
    "bb-desktop"
    "delta"
    "lody"
    "orca"
    "t3code"
  ];

  # Cross-harness dotfile targets shared by every host importing home/agents.
  harnesses = {
    pi = {
      instructions = {
        path = ".pi/agent/APPEND_SYSTEM.md";
        codemode = true;
      };
      skillsDir = ".pi/agent/skills";
    };
    codex = {
      instructions.path = ".codex/AGENTS.md";
      skillsDir = ".codex/skills";
    };
    gemini = {
      instructions.path = ".gemini/config/AGENTS.md";
      skillsDir = ".gemini/config/skills";
    };
    kimi = {
      instructions.path = ".kimi-code/AGENTS.md";
    };
    grok = {
      instructions.path = ".grok/AGENTS.md";
      skillsDir = ".grok/skills";
    };
    claude = {
      skillsDir = ".claude/skills";
    };
    agents = {
      skillsDir = ".agents/skills";
    };
  };

  upstreamSkillPath =
    pkgs: source: name:
    "${pkgs.agent-skills}/share/skills/agent-skills/${source}/${name}";
}
