{
  dsh-wox,
  pkgs,
  ...
}:
let
  dshWox = dsh-wox.packages.${pkgs.stdenv.hostPlatform.system};
in
{

  imports = [ dsh-wox.homeManagerModules.default ];

  programs.dsh-wox = {
    enable = true;
    # Set dsh.enable = false if `dsh` is already installed by another module.
    dsh.enable = true; # Optional: install a `.desktop` entry / `dsh-desktop` wrapper that execs `dsh --profile web`.
    desktopEntry.enable = true;

    profiles.web = {
      pruneRemoved = true;
      plugins = [
        dshWox.dsh-shell
        dshWox.dsh-llm-agy-acp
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
      ];
    };
  };
}
