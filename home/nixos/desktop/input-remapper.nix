{
  lib,
  osConfig,
  ...
}:
let
  remap = osConfig.modules.hardware.controllers.playstation.remap or null;
  preset = "presets/${remap.group}/${remap.preset}.json";
in
{
  config = lib.mkIf (remap != null) {
    xdg.configFile = {
      # input-remapper only reads presets, so a plain store copy is fine.
      "input-remapper-2/${preset}".source = ./input-remapper/${preset};

      # Hotplug autoload: whenever the controller connects, the udev rule
      # asks the daemon to apply this preset for this device group.
      "input-remapper-2/config.json".text = builtins.toJSON {
        autoload = {
          ${remap.group} = remap.preset;
        };
      };
    };
  };
}
