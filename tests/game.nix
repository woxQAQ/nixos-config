{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  host = flake.nixosConfigurations.woxQAQ;
  check =
    overrides: game: remap:
    let
      system = host.extendModules { modules = [ overrides ]; };
      inherit (system) config pkgs;
      packages = config.environment.systemPackages;
      files = config.home-manager.users.woxQAQ.xdg.configFile;
      group = "Sony Interactive Entertainment DualSense Wireless Controller";
      preset = "input-remapper-2/presets/${group}/touchpad-click.json";
      settings = "input-remapper-2/config.json";
    in
    assert (lib.elem pkgs.dolphin-emu packages) == game;
    assert (lib.elem pkgs.dolphin-emu config.services.udev.packages) == game;
    assert (lib.any (p: p.name == "dualsense-touchpad-remap") packages) == remap;
    assert config.services.input-remapper.enable == remap;
    assert config.services.input-remapper.enableUdevRules == remap;
    assert (config.systemd.user.services ? dualsense-autoload-user) == remap;
    assert (files ? ${preset}) == remap;
    assert (files ? ${settings}) == remap;
    assert
      remap
      ->
        (builtins.fromJSON files.${settings}.text).autoload.${group}
        == "touchpad-click";
    true;
in
{
  workstation = check { } true true;
  withoutGames = check {
    modules.desktop.game.enable = lib.mkForce false;
  } false true;
  mouseMode = check {
    modules.hardware.controllers.playstation.dualsenseTouchpad =
      lib.mkForce "mouse";
  } true false;
  withoutController = check {
    modules.hardware.controllers.playstation.enable = lib.mkForce false;
  } true false;
}
