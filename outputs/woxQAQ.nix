{
  mylib,
  inputs,
  ...
}@args:
let
  name = "woxQAQ";
in
{
  nixosConfigurations = {
    "${name}" = mylib.mkHost (
      args
      // {
        username = name;
        hostname = name;
        nixos-modules = [
          inputs.agenix.nixosModules.default
          inputs.disko.nixosModules.disko
          ../secrets/linux.nix
          ../hosts/${name}
          ../modules/x86_64-linux/system
          ../modules/x86_64-linux/desktop
          {
            modules.desktop = {
              environment = "umbriel";
              fcitx5.enable = true;
              game.enable = true;
              game.maa.enable = false;
            };
          }
          ../modules/x86_64-linux/packages
          (
            { pkgs, ... }:
            {
              modules.btop.package = pkgs.btop-rocm;
            }
          )
          ../modules/x86_64-linux/boot
          ../modules/x86_64-linux/services
          {
            # 借用 woxMac 的摄像头：RTSP 收流写入 /dev/video10
            modules.services.mac-camera.enable = true;
          }
          ../modules/hardware/cpu
          ../modules/hardware/fans
          ../modules/hardware/gpu
          ../modules/hardware/opengl
          ../modules/hardware/storage
          ../modules/hardware/audio
          ../modules/hardware/controllers
          ../modules/hardware/logitech
          {
            modules.hardware = {
              opengl.enable = true;
              controllers.playstation.enable = true;
              controllers.playstation.dualsenseTouchpad = "remap";
              logitech = {
                gaming.enable = true;
                solaar.enable = true;
              };
              amd = {
                enable = true;
                rocm.enable = true;
              };
            };
          }
          ../modules/public
          {
            modules.flclash = {
              enable = true;
              user = name;
            };
          }
        ];
        home-modules = [
          ../home/nixos
          ../hosts/${name}/home.nix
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
              vscode.enable = false;
              zed.enable = true;
              neovim.enable = true;
              helix.enable = true;
              playwright.enable = true;
              terminal.emulators = [ "ghostty" ];
              terminal.font-size = 15;
            };
          }
          ../home/nixos/desktop
        ];
      }
    );
  };
}
