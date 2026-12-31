{
  mylib,
  inputs,
  system,
  ...
}@args:
let
  name = "woxMac";
  darwin-modules = [
    inputs.agenix.darwinModules.default
    ../hosts/${name}
    ../modules/${system}
    ../modules/public
    ../secrets/darwin.nix
    {
      modules.flclash.enable = true;
      modules.darwin = {
        rime.enable = true;
        camera-push.enable = true;
        brew.casks = [
          # keep-sorted start
          "feishu"
          "google-chrome"
          # nixpkgs pins koodo-reader to electron_41, which is marked EOL/insecure;
          # the cask ships the upstream-signed binary instead
          # "koodo-reader"
          # a gba emulators to play gba games
          "mgba-app"
          # Open broadcast studio
          "obs"
          "pixpin"
          "raycast"
          # nixpkgs builds zotero against Firefox ESR 140, which is EOL and marked
          # insecure; the cask ships the upstream-signed binary instead
          "zotero"
          # keep-sorted end
        ];
      };
    }
  ];
  home-modules = [
    ../home/darwin
  ]
  ++ [
    ../home/agents
    {
      modules.agents = {
        cli = [
          "antigravity-cli"
          "claude-code"
          "grok"
        ];
        desktop = [
          "antigravity-hub"
          "bb-desktop"
          "delta"
          "orca"
          "t3code"
        ];
        dsh.enable = true;
      };
    }
    ../home/public/profiles/workstation.nix
    {
      modules.public = {
        cloud-native.enable = true;
        zed.enable = true;
        vscode.enable = true;
        neovim.enable = true;
        helix.enable = true;
        playwright.enable = true;
        terminal = {
          emulators = [
            "ghostty"
          ];
          font-size = 15;
          font-family = "IoskeleyMonoTerm Nerd Font Mono";
          # Yozai(悠哉字体) 的手写圆润字形作为 CJK fallback
          # font-family-fallbacks = [ "Yozai" ];
        };
      };
    }
  ];
  modules_ = {
    inherit darwin-modules home-modules;
    username = "woxqaq";
    hostname = name;
  };
in
{
  darwinConfigurations = {
    "${name}" = mylib.mkDarwin (args // modules_);
  };
}
