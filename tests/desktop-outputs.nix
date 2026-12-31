{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;

  evalWoxQAQ =
    overrides:
    (flake.nixosConfigurations.woxQAQ.extendModules {
      modules = [ overrides ];
    }).config.home-manager.users.woxQAQ;

  positionsOf =
    home:
    builtins.listToAttrs (
      map (item: {
        inherit (item) name;
        value = item.position;
      }) home.modules.desktop.outputs.resolved
    );

  sizesOf =
    home:
    builtins.listToAttrs (
      map (item: {
        inherit (item) name;
        value = item.logical;
      }) home.modules.desktop.outputs.resolved
    );

  defaultHome = flake.nixosConfigurations.woxQAQ.config.home-manager.users.woxQAQ;

  triDisplayItems = transform: [
    {
      name = "HDMI-A-2";
      mode = "1920x1080@144.000";
      scale = 1.25;
      inherit transform;
    }
    {
      name = "DP-4";
      mode = "2560x1440@179.998";
      scale = 1.25;
      focusAtStartup = true;
    }
    {
      name = "DP-3";
      mode = "2560x1440@144.000";
      scale = 1.25;
    }
  ];

  triDisplay =
    transform: align:
    evalWoxQAQ {
      home-manager.users.woxQAQ.modules.desktop.outputs = {
        align = lib.mkForce align;
        items = lib.mkForce (triDisplayItems transform);
      };
    };

  niriRotated = evalWoxQAQ {
    modules.desktop.environment = lib.mkForce "niri";
    home-manager.users.woxQAQ.modules.desktop.outputs = {
      align = lib.mkForce "center";
      items = lib.mkForce (triDisplayItems "90");
    };
  };

  negativeOffset = evalWoxQAQ {
    home-manager.users.woxQAQ.modules.desktop.outputs.items = lib.mkForce [
      {
        name = "HDMI-A-2";
        mode = "1920x1080@144.000";
        scale = 1.25;
      }
      {
        name = "DP-4";
        mode = "2560x1440@179.998";
        scale = 1.25;
        yOffset = -100;
        focusAtStartup = true;
      }
      {
        name = "DP-3";
        mode = "2560x1440@144.000";
        scale = 1.25;
      }
    ];
  };

  fractionalScale = evalWoxQAQ {
    home-manager.users.woxQAQ.modules.desktop.outputs.items = lib.mkForce [
      {
        name = "DP-1";
        mode = "2560x1440@144.000";
        scale = 1.5;
      }
      {
        name = "DP-2";
        mode = "1920x1080@60.000";
        scale = 1.5;
      }
    ];
  };

  isContiguousRow =
    resolved:
    let
      step =
        lib.foldl'
          (acc: item: {
            ok = acc.ok && builtins.elemAt item.position 0 == acc.nextX;
            nextX = acc.nextX + item.logical.width;
          })
          {
            ok = true;
            nextX = 0;
          }
          resolved;
      ys = map (item: builtins.elemAt item.position 1) resolved;
      minY = lib.foldl' lib.min (builtins.head ys) ys;
    in
    resolved != [ ] && step.ok && minY == 0;
in
{
  woxQAQHostInvariants =
    assert isContiguousRow defaultHome.modules.desktop.outputs.resolved;
    assert defaultHome.xdg.configFile ? "umbriel/umbriel-hardware.toml";
    assert !(defaultHome.xdg.configFile ? "niri/niri-hardware.kdl");
    assert builtins.isString defaultHome.home.activationPackage.drvPath;
    true;

  normalRow =
    let
      home = triDisplay "normal" "top";
    in
    assert
      positionsOf home == {
        HDMI-A-2 = [
          0
          0
        ];
        DP-4 = [
          1536
          0
        ];
        DP-3 = [
          3584
          0
        ];
      };
    assert
      sizesOf home == {
        HDMI-A-2 = {
          width = 1536;
          height = 864;
        };
        DP-4 = {
          width = 2048;
          height = 1152;
        };
        DP-3 = {
          width = 2048;
          height = 1152;
        };
      };
    assert builtins.isString home.home.activationPackage.drvPath;
    true;

  rotatedTop =
    let
      home = triDisplay "90" "top";
    in
    assert
      positionsOf home == {
        HDMI-A-2 = [
          0
          0
        ];
        DP-4 = [
          864
          0
        ];
        DP-3 = [
          2912
          0
        ];
      };
    assert builtins.isString home.home.activationPackage.drvPath;
    true;

  rotatedCenter =
    let
      home = triDisplay "flipped-270" "center";
    in
    assert
      positionsOf home == {
        HDMI-A-2 = [
          0
          0
        ];
        DP-4 = [
          864
          192
        ];
        DP-3 = [
          2912
          192
        ];
      };
    assert builtins.isString home.home.activationPackage.drvPath;
    true;

  rotatedBottom =
    let
      home = triDisplay "270" "bottom";
    in
    assert
      positionsOf home == {
        HDMI-A-2 = [
          0
          0
        ];
        DP-4 = [
          864
          384
        ];
        DP-3 = [
          2912
          384
        ];
      };
    assert builtins.isString home.home.activationPackage.drvPath;
    true;

  negativeYOffsetNormalized =
    assert
      positionsOf negativeOffset == {
        HDMI-A-2 = [
          0
          100
        ];
        DP-4 = [
          1536
          0
        ];
        DP-3 = [
          3584
          100
        ];
      };
    assert builtins.isString negativeOffset.home.activationPackage.drvPath;
    true;

  fractionalScaleTruncates =
    # 2560 / 1.5 = 1706.66... -> 1706, matching wlroots wlr_output_effective_resolution.
    assert
      positionsOf fractionalScale == {
        DP-1 = [
          0
          0
        ];
        DP-2 = [
          1706
          0
        ];
      };
    assert builtins.isString fractionalScale.home.activationPackage.drvPath;
    true;

  niriSingleSource =
    let
      kdl = niriRotated.xdg.configFile."niri/niri-hardware.kdl".text;
    in
    assert niriRotated.xdg.configFile ? "niri/niri-hardware.kdl";
    assert !(niriRotated.xdg.configFile ? "umbriel/umbriel-hardware.toml");
    assert lib.hasInfix ''
      output "HDMI-A-2" {
        mode "1920x1080@144.000"
        scale 1.25
        transform "90"
        position x=0 y=0
      }'' kdl;
    assert lib.hasInfix ''
      output "DP-4" {
        mode "2560x1440@179.998"
        scale 1.25
        transform "normal"
        position x=864 y=192
        focus-at-startup
      }'' kdl;
    assert lib.hasInfix ''
      output "DP-3" {
        mode "2560x1440@144.000"
        scale 1.25
        transform "normal"
        position x=2912 y=192
      }'' kdl;
    assert builtins.isString niriRotated.home.activationPackage.drvPath;
    true;
}
