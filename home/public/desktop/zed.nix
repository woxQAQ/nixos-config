{
  lib,
  pkgs,
  config,
  ...
}:
let
  inherit (lib) getExe getExe';
  cfg = config.modules.public.zed;

  # An explicit binary path bypasses Zed's adapter, including its default arguments.
  command = path: arguments: { inherit path arguments; };
  stdio = path: command path [ "--stdio" ];
  vscodeServer =
    language:
    stdio (
      getExe' pkgs.vscode-langservers-extracted "vscode-${language}-language-server"
    );
in
{
  config = lib.mkIf cfg.enable {
    home.packages = with pkgs; [
      # declare font packages to avoid font missing
      (
        if pkgs.stdenv.hostPlatform.isLinux then
          ioskeley-chillround
        else
          ioskeley-mono.term-nf
      )
      inter-noto-sans-sc
      chillroundf

      nixd
      oxfmt
      pyright
    ];
    programs.zed-editor = {
      enable = true;
      package =
        if pkgs.stdenv.hostPlatform.isDarwin then
          pkgs.zed-editor-bin
        else
          pkgs.zed-editor;
      mutableUserSettings = false;
      extensions = [
        # keep-sorted start
        "catppuccin"
        "catppuccin-icons"
        "colored-zed-icons-theme"
        "csharp"
        "dockerfile"
        "git-firefly"
        "go-snippets"
        "helm"
        "html"
        "java"
        "just"
        "lua"
        "make"
        "material-icon-theme"
        "nix"
        "nu"
        "prisma"
        "proto"
        "rust-snippets"
        "scheme"
        "sql"
        "svelte"
        "svelte-snippets"
        "terraform"
        "toml"
        "vscode-dark-modern"
        "vscode-icons"
        "vue"
        "xml"
        # keep-sorted end
      ];
      userSettings = {
        context_servers = { };
        markdown_preview = {
          font_family = "ChillRoundF";
        };
        # Nix manages updates; the app bundle in the store is read-only.
        auto_update = false;
        diff_view_style = "unified";
        diagnostics = {
          inline = {
            enabled = false;
          };
        };
        outline_panel = {
          dock = "right";
        };
        collaboration_panel = {
          dock = "right";
        };
        project_panel = {
          dock = "right";
          hide_hidden = false;
          hide_root = false;
          entry_spacing = "comfortable";
          auto_fold_dirs = false;
          button = true;
          git_status = true;
        };
        agent_servers = {
          codex-acp = {
            default_config_options = {
              mode = "agent-full-access";
              reasoning_effort = "xhigh";
            };
            type = "registry";
          };
          pi-acp = {
            default_config_options = {
              thought_level = "high";
              model = "kimi-coding/k3";
            };
            type = "registry";
          };
          kimi = {
            type = "registry";
          };
          amp-acp = {
            type = "registry";
          };
          antigravity-acp = {
            type = "registry";
          };
        };
        inlay_hints = {
          enabled = false;
          show_type_hints = true;
        };
        indent_guides = {
          enabled = true;
          coloring = "indent_aware";
        };
        current_line_highlight = "all";
        text_rendering_mode = "platform_default";
        ui_font_family = "Inter Noto Sans SC";
        terminal = {
          toolbar = {
            breadcrumbs = false;
          };
          font_size = 15;
          shell = {
            program = "nu";
          };
          env = {
            EDITOR = "zed --wait";
          };
        };
        file_types = {
          Dockerfile = [
            "Dockerfile"
            "Dockerfile.*"
          ];
          JSON = [
            "json"
            "jsonc"
          ];
        };
        git_panel = {
          tree_view = false;
          dock = "right";
        };
        git = {
          inline_blame = {
            enabled = true;
          };
        };
        session = {
          trust_all_worktrees = true;
        };
        status_bar = { };
        gutter = {
          line_numbers = true;
        };
        cursor_shape = "bar";
        cursor_blink = false;
        use_system_window_tabs = true;
        show_whitespaces = "all";
        hard_tabs = true;
        relative_line_numbers = "enabled";
        tab_bar = {
          show = true;
        };
        scrollbar = { };
        tabs = {
          show_diagnostics = "errors";
        };
        which_key = {
          enabled = true;
        };
        centered_layout = {
          left_padding = 0.15;
          right_padding = 0.15;
        };
        buffer_line_height = "comfortable";
        agent = {
          dock = "left";
        };
        icon_theme = "Material Icon Theme";
        vim_mode = true;
        ui_font_size = 16;
        buffer_font_family =
          if pkgs.stdenv.hostPlatform.isLinux then
            "Ioskeley ChillRound Mono"
          else
            "IoskeleyMonoTerm Nerd Font Mono";
        buffer_font_size = 14;
        file_finder = {
          modal_max_width = "medium";
        };
        theme = {
          mode = "system";
          light = lib.mkDefault "Catppuccin Latte";
          dark = lib.mkDefault "Catppuccin Macchiato";
        };
        format_on_save = "off";
        languages = {
          Nix = {
            language_servers = [
              "nixd"
              "!nil"
            ];
          };
          Markdown = {
            formatter = {
              external = {
                command = "oxfmt";
              };
            };
          };
          Rust = {
            inlay_hints = {
              enabled = true;
            };
          };
          Python = {
            language_servers = [
              "pyright"
            ];
            inlay_hints = {
              enabled = true;
            };
          };
          Go = {
            formatter = "language_server";
          };
        };
        lsp = {
          bash-language-server.binary = command (getExe pkgs.bash-language-server) [
            "start"
          ];
          buf.binary = command (getExe pkgs.buf) [
            "lsp"
            "serve"
          ];
          clangd.binary.path = getExe' pkgs.clang-tools "clangd";
          color-lsp.binary.path = getExe pkgs.color-lsp;
          docker-language-server.binary = command (getExe pkgs.docker-language-server) [
            "start"
            "--stdio"
          ];
          dockerfile-language-server.binary = stdio (
            getExe pkgs.dockerfile-language-server
          );
          eslint.binary = vscodeServer "eslint";
          gopls.binary = command (getExe pkgs.gopls) [ "-mode=stdio" ];
          helm = {
            binary = command (getExe pkgs.helm-ls) [ "serve" ];
            settings.yamlls.path = getExe pkgs.yaml-language-server;
          };
          # Let the Java extension supply per-worktree data directories and JVM arguments.
          jdtls.settings = {
            data_directory = "${config.xdg.cacheHome}/zed/jdtls";
            jdtls_launcher = getExe pkgs.jdt-language-server;
            lombok_jar = "${pkgs.lombok}/share/java/lombok.jar";
          };
          json-language-server.binary = vscodeServer "json";
          just-lsp.binary.path = getExe pkgs.just-lsp;
          lemminx.binary.path = getExe pkgs.lemminx;
          lua-language-server.binary.path = getExe pkgs.lua-language-server;
          nixd = {
            binary.path = getExe pkgs.nixd;
            settings.diagnostic.suppress = [ "sema-extra-with" ];
          };
          nu.binary = command (getExe config.programs.nushell.package) [ "--lsp" ];
          package-version-server.binary.path = getExe pkgs.package-version-server;
          prisma-language-server.binary = stdio (getExe pkgs.prisma-language-server);
          protols.binary.path = getExe pkgs.protols;
          pyright.binary = stdio (getExe' pkgs.pyright "pyright-langserver");
          roslyn.binary = command (getExe pkgs.roslyn-ls) [
            "--stdio"
            "--autoLoadProjects"
          ];
          rust-analyzer.binary.path = getExe pkgs.rust-analyzer;
          svelte-language-server.binary = stdio (getExe pkgs.svelte-language-server);
          tailwindcss-language-server.binary = stdio (
            getExe pkgs.tailwindcss-language-server
          );
          taplo.binary = command (getExe pkgs.taplo) [
            "lsp"
            "stdio"
          ];
          terraform-ls.binary = command (getExe pkgs.terraform-ls) [ "serve" ];
          vscode-css-language-server.binary = vscodeServer "css";
          vscode-html-language-server.binary = vscodeServer "html";
          vtsls.binary = stdio (getExe pkgs.vtsls);
          vue-language-server.binary = stdio (getExe pkgs.vue-language-server);
          yaml-language-server.binary = stdio (getExe pkgs.yaml-language-server);
        };
        telemetry = {
          diagnostics = true;
          metrics = false;
        };
      };
    };
  };
}
