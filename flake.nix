{
  description = "woxQAQ's NixOS flake";

  outputs = inputs: import ./outputs inputs;
  inputs = {
    # keep-sorted start block=yes newline_separated=yes
    # ...
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.darwin.follows = "nix-darwin";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dsh-wox = {
      # url = "github:woxQAQ/dsh-wox";
      url = "git+ssh://git@github.com/woxQAQ/dsh-wox.git?shallow=1";
      # inputs.llm-agents.follows = "llm-agents";
    };

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    helix = {
      url = "github:woxQAQ/helix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      # Do not add nixpkgs follows here: this flake moves with nixpkgs-unstable
      # HEAD and uses hooks (e.g. installAgentSkills) that our pinned nixpkgs
      # channels may not have yet.
    };

    luciole = {
      url = "github:noctalia-dev/luciole/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    neuve = {
      url = "github:woxQAQ/neuve";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs-darwin";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixpkgs-darwin.url = "github:nixos/nixpkgs/nixpkgs-unstable";

    nixpkgs-fast = {
      url = "github:nixos/nixpkgs/nixpkgs-unstable";
    };

    # FlClash 0.9.6 needs Flutter >= 3.50.2. Dart 3.14.0 in 3.50.1
    # crashes during AOT compilation of _SetupConfigApplier.apply.
    nixpkgs-flutter.url = "github:NixOS/nixpkgs/a60df1921423a251f84dc025f63f47759067c949";

    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-25.05";

    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-26.11";

    nixvim = {
      url = "github:nix-community/nixvim";
    };

    noctalia = {
      url = "github:noctalia-dev/noctalia/v5.8.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia-greeter = {
      url = "github:noctalia-dev/noctalia-greeter/v1.7.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nu_scripts = {
      url = "github:nushell/nu_scripts";
      flake = false;
    };

    obelisk = {
      url = "github:tommy0103/obelisk";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pi-agy = {
      url = "github:woxQAQ/pi-agy";
      flake = false;
    };

    secrets = {
      url = "git+ssh://git@github.com/woxQAQ/nix-secrets.git?shallow=1";
      flake = false;
    };

    t3code = {
      url = "github:woxQAQ/t3code";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tuios = {
      url = "github:Gaurav-Gosain/tuios/v0.13.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    umbriel = {
      url = "github:noctalia-dev/umbriel/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    woxVim = {
      url = "github:woxQAQ/nixvim";
      # inputs.nixpkgs.follows = "nixpkgs";
    };
    # keep-sorted end
  };

  # outputs = inputs: import ./outputs inputs;
}
