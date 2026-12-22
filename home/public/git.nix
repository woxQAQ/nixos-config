{
  username,
  pkgs,
  lib,
  ...
}:
{
  programs = {
    lazygit = {
      enable = true;
      enableNushellIntegration = true;
    };
    delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        diff-so-fancy = true;
        line-numbers = true;
        true-color = "always";
      };
    };

    mergiraf = {
      enable = true;
      enableGitIntegration = true;
      enableJujutsuIntegration = true;
    };
  };

  programs.git = {
    enable = true;
    lfs = {
      enable = true;
      # Use a PATH-relative git-lfs instead of baking a store path into the
      # generated git config; a pinned path breaks after GC and trips
      # git-lfs's install check ("filter.lfs.process should be ...").
      # git-lfs stays on PATH via modules/public/packages/core.nix.
      package = null;
    };
    signing = {
      format = "openpgp";
      key = "4E917344775115A2!";
      signByDefault = true;
    };
    settings = {
      user = {
        name = if pkgs.stdenv.hostPlatform.isLinux then username else "woxQAQ";
        email = lib.mkDefault "woxqaq@gmail.com";
      };
      fetch = {
        prune = true;
        pruneTags = true;
      };
      push.autoSetupRemote = true;
      init.defaultBranch = "main";
      trim.bases = "develop,master,main";
      pull.rebase = true;
      log.date = "iso";
      merge.conflictStyle = lib.mkForce "zdiff3";
      diff.algorithm = "histogram";
      branch.sort = "committerdate";
      aliases = {
        p = "pull --ff-only";
        graph = "log --decorate --oneline --graph";
        cm = "commit -m"; # commit via `git cm <message>`
        ca = "commit -am"; # commit all changes via `git ca <message>`
        amend = "commit --amend -m";
      };
    };
  };
}
