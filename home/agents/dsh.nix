{
  config,
  dsh-wox,
  lib,
  pkgs,
  ...
}:
let
  catalog = import ./catalog.nix;
  cfg = config.modules.agents.dsh;
  dshWox = dsh-wox.packages.${pkgs.stdenv.hostPlatform.system};
  yamlFormat = pkgs.formats.yaml { };

  # Build a configuration-only DSH bundle derivation from a Cordis loader patch.
  mkPatchBundle =
    {
      pname,
      version ? "0.1.0",
      title,
      titleZh ? title,
      description,
      descriptionZh ? description,
      patch,
    }:
    let
      packageJson = pkgs.writeText "${pname}-package.json" (
        builtins.toJSON {
          name = pname;
          inherit version description;
          private = true;
          type = "module";
          exports = {
            "./package.json" = "./package.json";
            "./locale/*.json" = "./locale/*.json";
          };
          files = [
            "cordis.patch.yml"
            "locale/*.json"
          ];
          dsh.bundle.patch = "./cordis.patch.yml";
        }
      );
      patchFile = yamlFormat.generate "${pname}-cordis.patch.yml" patch;
      localeEn = pkgs.writeText "${pname}-en.json" (
        builtins.toJSON {
          meta = {
            inherit title description;
          };
        }
      );
      localeZh = pkgs.writeText "${pname}-zh.json" (
        builtins.toJSON {
          meta = {
            title = titleZh;
            description = descriptionZh;
          };
        }
      );
    in
    pkgs.runCommand "${pname}-${version}" { } ''
      mkdir -p "$out/locale"
      cp "${packageJson}" "$out/package.json"
      cp "${patchFile}" "$out/cordis.patch.yml"
      cp "${localeEn}" "$out/locale/en.json"
      cp "${localeZh}" "$out/locale/zh.json"
    '';

  tempadDevSkills = pkgs.linkFarm "dsh-mcp-tempad-dev-skills" (
    map
      (name: {
        inherit name;
        path = catalog.upstreamSkillPath pkgs "tempad-dev" name;
      })
      [
        "figma-design-to-code"
        "design-in-figma"
      ]
  );

  dshMcpTempadDev = mkPatchBundle {
    pname = "dsh-mcp-tempad-dev";
    title = "TemPad Dev MCP";
    description = "Connects the TemPad Dev MCP server over stdio and exposes its Figma skills in DSH.";
    descriptionZh = "通过 stdio 接入 TemPad Dev MCP 服务器，并仅在 DSH 中挂载其 Figma skills。";
    patch = [
      {
        insert = [
          {
            id = "mcp-tempad-dev";
            name = "@deepseek-ai/dsh-mcp-client";
            config = {
              serverName = "tempad-dev";
              transport = "stdio";
              command = "npx";
              args = [
                "-y"
                "@tempad-dev/mcp@latest"
                "--runtime-updates=stable"
              ];
            };
          }
          {
            id = "skill-tempad-dev";
            name = "@deepseek-ai/dsh-skill-filesystem";
            config = {
              providerName = "tempad-dev";
              includeDefaultRoots = false;
              bundledSkillDir = "${tempadDevSkills}";
              watch = false;
            };
          }
        ];
      }
    ];
  };
in
{
  imports = [ dsh-wox.homeManagerModules.default ];

  programs.dsh-wox = lib.mkIf cfg.enable {
    enable = true;
    # Set dsh.enable = false if `dsh` is already installed by another module.
    dsh.enable = true; # Optional: install a `.desktop` entry / `dsh-desktop` wrapper that execs `dsh --profile web`.
    desktopEntry.enable = true;

    profiles.web = {
      pruneRemoved = true;
      plugins = [
        dshWox.dsh-shell
        dshWox.dsh-acp
        dshWox.dsh-acp-agy
        dshWox.dsh-sidebar-enhance
        dshWox.dsh-code-browser
        dshWox.dsh-file-icons
        dshWox.dsh-file-picker
        dshWox.dsh-fonts
        dshWox.dsh-mermaid
        dshWox.dsh-plugin-manager-fast
        dshWox.dsh-subprocess-fast
        dshWox.dsh-diff-fast
        dshWox.dsh-session-switch-fast
        dshWox.dsh-composer-markdown
        dshWox.dsh-workbench
        dshMcpTempadDev
      ];
    };
  };
}
