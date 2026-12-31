{ pkgs, ... }:
let
  envFile = "/var/lib/libretv/libretv.env";
in
{
  virtualisation.oci-containers = {
    backend = "podman";
    containers.libretv = {
      # LibreTV 2.24.6
      image = "ghcr.io/librespark/libretv@sha256:8d2d91c6be418089c198c1ca9f719c5dd292386ecc36d1d4b90b502472ae0c43";
      ports = [ "127.0.0.1:8083:8080" ];
      environment = {
        DEFAULT_SUBSCRIPTIONS = builtins.toJSON [
          {
            name = "LibreTV 双源合集";
            url = "https://fastly.jsdelivr.net/gh/haojun19980728-prog/libretv-source-list@main/libretv-sources.json";
            refreshDays = 7;
          }
        ];
        DEFAULT_RECOMMEND_SOURCE = "douban";
      };
      environmentFiles = [ envFile ];
    };
  };

  systemd.services.podman-libretv = {
    serviceConfig = {
      StateDirectory = "libretv";
      StateDirectoryMode = "0700";
    };
    preStart = ''
      if [ ! -s ${envFile} ]; then
        umask 077
        password=$(${pkgs.openssl}/bin/openssl rand -hex 16)
        printf "PASSWORD=%s\n" "$password" > ${envFile}.tmp
        mv ${envFile}.tmp ${envFile}
      fi
    '';
  };
}
