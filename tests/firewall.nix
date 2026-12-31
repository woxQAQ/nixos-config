{ flake }:
let
  inherit (flake.inputs.nixpkgs) lib;
  host = flake.nixosConfigurations.selfcloud;
  withServices =
    services: (host.extendModules { modules = [ { inherit services; } ]; }).config;
  check =
    cfg: samba: jellyfin:
    let
      inherit (cfg.networking.firewall) allowedTCPPorts allowedUDPPorts;
      tcp = port: lib.elem port allowedTCPPorts;
      udp = port: lib.elem port allowedUDPPorts;
    in
    assert cfg.networking.firewall.enable;
    assert lib.all (p: tcp p == samba) [
      139
      445
      5357
    ];
    assert lib.all (p: udp p == samba) [
      137
      138
      3702
    ];
    assert lib.all (p: tcp p == jellyfin) [
      8096
      8920
    ];
    assert lib.all (p: udp p == jellyfin) [
      1900
      7359
    ];
    assert udp 5353;
    true;
in
{
  enabled = check host.config true true;
  sambaClosed = check (withServices {
    samba.openFirewall = lib.mkForce false;
  }) false true;
  jellyfinClosed = check (withServices {
    jellyfin.openFirewall = lib.mkForce false;
  }) true false;
  disabled =
    let
      cfg = withServices {
        samba.enable = lib.mkForce false;
        jellyfin.enable = lib.mkForce false;
      };
    in
    assert !cfg.services.samba-wsdd.enable;
    assert !(cfg.services.avahi.extraServiceFiles ? smb);
    check cfg false false;
}
