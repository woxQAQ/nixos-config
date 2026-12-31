{
  pkgs,
  lib,
  osConfig,
  config,
  ...
}:
let
  cfg = config.modules.desktop.outputs;
  desktopEnv = osConfig.modules.desktop.environment;
  tomlFormat = pkgs.formats.toml { };

  modePattern = "^([1-9][0-9]*)x([1-9][0-9]*)(@[0-9]+(\\.[0-9]+)?)?$";
  quarterTurns = [
    "90"
    "270"
    "flipped-90"
    "flipped-270"
  ];
  reservedUmbrielKeys = [
    "mode"
    "position"
    "scale"
    "transform"
    "focus_at_startup"
  ];

  parseMode =
    item:
    let
      match = builtins.match modePattern item.mode;
    in
    if match == null then
      throw "modules.desktop.outputs: output '${item.name}' has invalid mode '${item.mode}' (expected WIDTHxHEIGHT[@HZ])"
    else
      {
        width = lib.toInt (builtins.elemAt match 0);
        height = lib.toInt (builtins.elemAt match 1);
      };

  logicalSize =
    item:
    let
      physical = parseMode item;
      rotated = lib.elem item.transform quarterTurns;
      transformedWidth = if rotated then physical.height else physical.width;
      transformedHeight = if rotated then physical.width else physical.height;
    in
    {
      # Match wlroots wlr_output_effective_resolution (truncating toward zero)
      # so adjacent outputs never open a 1px gap that blocks pointer crossing.
      width = builtins.floor (transformedWidth / item.scale);
      height = builtins.floor (transformedHeight / item.scale);
    };

  placedOutputs =
    let
      sized = map (item: item // { logical = logicalSize item; }) cfg.items;
      maxHeight = lib.foldl' (acc: item: lib.max acc item.logical.height) 0 sized;
      alignY =
        height:
        if cfg.align == "top" then
          0
        else if cfg.align == "center" then
          (maxHeight - height) / 2
        else
          maxHeight - height;
      positioned =
        (lib.foldl'
          (
            acc: item:
            let
              x = acc.nextX;
              y = alignY item.logical.height + item.yOffset;
            in
            {
              nextX = x + item.logical.width;
              items = acc.items ++ [
                (item // { inherit x y; })
              ];
            }
          )
          {
            nextX = 0;
            items = [ ];
          }
          sized
        ).items;
      minY =
        if positioned == [ ] then
          0
        else
          lib.foldl' (acc: item: lib.min acc item.y) (builtins.head positioned).y
            positioned;
    in
    map (
      item:
      let
        y = item.y - minY;
      in
      item
      // {
        inherit y;
        position = [
          item.x
          y
        ];
      }
    ) positioned;

  umbrielOutputEntry =
    item:
    item.extraUmbriel
    // {
      inherit (item)
        mode
        position
        scale
        transform
        ;
    }
    // lib.optionalAttrs item.focusAtStartup {
      focus_at_startup = true;
    };

  umbrielSettings = {
    output = builtins.listToAttrs (
      map (item: {
        inherit (item) name;
        value = umbrielOutputEntry item;
      }) placedOutputs
    );
  };

  renderNiriOutput =
    item:
    let
      extraLines =
        if item.extraNiri == "" then
          [ ]
        else
          map (line: if line == "" then "" else "  ${line}") (
            lib.splitString "\n" (lib.removeSuffix "\n" item.extraNiri)
          );
      lines = [
        "output ${builtins.toJSON item.name} {"
        "  mode ${builtins.toJSON item.mode}"
        "  scale ${builtins.toJSON item.scale}"
        "  transform ${builtins.toJSON item.transform}"
        "  position x=${toString item.x} y=${toString item.y}"
      ]
      ++ lib.optional item.focusAtStartup "  focus-at-startup"
      ++ extraLines
      ++ [ "}" ];
    in
    lib.concatStringsSep "\n" lines;

  niriConfigText = "${
    lib.concatMapStringsSep "\n\n" renderNiriOutput placedOutputs
  }\n";

  outputSubmodule = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Connector name (e.g. DP-4) or monitor identity.";
      };
      mode = lib.mkOption {
        type = lib.types.str;
        description = "Explicit display mode in WIDTHxHEIGHT[@HZ] form.";
      };
      scale = lib.mkOption {
        type = lib.types.number;
        default = 1.0;
        description = "Logical output scale factor.";
      };
      transform = lib.mkOption {
        type = lib.types.enum [
          "normal"
          "90"
          "180"
          "270"
          "flipped"
          "flipped-90"
          "flipped-180"
          "flipped-270"
        ];
        default = "normal";
        description = "Output rotation or reflection.";
      };
      focusAtStartup = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Focus this output on compositor startup.";
      };
      yOffset = lib.mkOption {
        type = lib.types.int;
        default = 0;
        description = "Per-output vertical offset in logical pixels applied on top of align.";
      };
      extraUmbriel = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
        description = "Additional Umbriel [output.<name>] keys merged alongside computed fields.";
      };
      extraNiri = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional raw KDL lines inserted inside the Niri output block.";
      };
    };
  };

  names = map (item: item.name) cfg.items;
  duplicateNames = lib.unique (
    lib.filter (name: lib.count (candidate: candidate == name) names > 1) names
  );
  invalidModes = lib.filter (
    item: builtins.match modePattern item.mode == null
  ) cfg.items;
  invalidScales = lib.filter (
    item:
    if desktopEnv == "umbriel" then
      item.scale < 0.25 || item.scale > 4.0
    else
      item.scale <= 0
  ) cfg.items;
  conflictingUmbrielKeys = lib.concatMap (
    item:
    map (key: "${item.name}.${key}") (
      lib.filter (key: item.extraUmbriel ? ${key}) reservedUmbrielKeys
    )
  ) cfg.items;
  hasOutputs = cfg.items != [ ];
in
{
  options.modules.desktop.outputs = {
    align = lib.mkOption {
      type = lib.types.enum [
        "top"
        "center"
        "bottom"
      ];
      default = "top";
      description = "Vertical alignment across the horizontal output row.";
    };
    items = lib.mkOption {
      type = lib.types.listOf outputSubmodule;
      default = [ ];
      description = "Ordered physical outputs from left to right; positions are derived automatically.";
    };
    resolved = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      readOnly = true;
      internal = true;
      description = "Resolved output geometry (logical size and normalized [x, y] position) derived from items.";
    };
  };

  config = {
    modules.desktop.outputs.resolved =
      if invalidModes == [ ] && invalidScales == [ ] then
        map (item: {
          inherit (item)
            name
            mode
            scale
            transform
            focusAtStartup
            logical
            position
            ;
        }) placedOutputs
      else
        [ ];

    assertions = lib.mkIf hasOutputs [
      {
        assertion = duplicateNames == [ ];
        message = "modules.desktop.outputs.items contains duplicate output names: ${lib.concatStringsSep ", " duplicateNames}";
      }
      {
        assertion = invalidModes == [ ];
        message = "modules.desktop.outputs.items requires explicit WIDTHxHEIGHT[@HZ] modes; invalid: ${
          lib.concatMapStringsSep ", " (item: "${item.name}=${item.mode}") invalidModes
        }";
      }
      {
        assertion = invalidScales == [ ];
        message = "modules.desktop.outputs.items contains out-of-range scale values: ${
          lib.concatMapStringsSep ", " (
            item: "${item.name}=${builtins.toJSON item.scale}"
          ) invalidScales
        }";
      }
      {
        assertion = conflictingUmbrielKeys == [ ];
        message = "modules.desktop.outputs.items.extraUmbriel must not redefine managed keys (${lib.concatStringsSep ", " reservedUmbrielKeys}): ${lib.concatStringsSep ", " conflictingUmbrielKeys}";
      }
    ];

    xdg.configFile = lib.mkMerge [
      (lib.mkIf (hasOutputs && desktopEnv == "umbriel") {
        "umbriel/umbriel-hardware.toml".source =
          tomlFormat.generate "umbriel-hardware.toml" umbrielSettings;
      })
      (lib.mkIf (hasOutputs && desktopEnv == "niri") {
        "niri/niri-hardware.kdl".text = niriConfigText;
      })
    ];
  };
}
