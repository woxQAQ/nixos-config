{ flake }:
let
  inherit (flake.inputs) home-manager;
  inherit (flake.nixosConfigurations.woxQAQ) pkgs;
  inherit (pkgs) lib;
  raft = pkgs.raft-desktop;
  withoutPi = raft.override { pi = null; };
  custom = raft.overrideAttrs (old: {
    passthru = old.passthru // {
      pi = pkgs.hello;
    };
  });
  evaluate =
    user: system:
    (home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs.osConfig.environment.systemPackages = system;
      modules = [
        ../home/public/raft-desktop.nix
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "26.05";
            packages = user;
          };
          programs.zsh.enable = true;
          programs.bash.enable = true;
        }
      ];
    }).config;
  shim = cfg: toString (cfg.xdg.dataFile."raft-desktop/bin/pi".source or "");
  disabled =
    cfg:
    assert shim cfg == "";
    assert !(lib.hasInfix "raft-computer" cfg.programs.zsh.initContent);
    assert !(lib.hasInfix "raft-computer" cfg.programs.bash.bashrcExtra);
    true;
in
{
  absent = disabled (evaluate [ ] [ ]);
  optionalPi = disabled (evaluate [ withoutPi ] [ raft ]);
  systemPackage =
    assert shim (evaluate [ ] [ raft ]) == "${raft.pi}/bin/pi";
    true;
  userOverride =
    let
      cfg = evaluate [ custom ] [ raft ];
    in
    assert shim cfg == "${custom.pi}/bin/pi";
    assert lib.hasInfix "raft-computer" cfg.programs.zsh.initContent;
    assert lib.hasInfix "raft-computer" cfg.programs.bash.bashrcExtra;
    true;
}
