{
  config,
  pkgs,
  ...
}:
let
  mangaDir = "/mnt/data/1000/manga";

  # nixpkgs currently packages 2.1.1867, which lacks Extension API v1.6 and
  # protobuf (`index.pb`) extension stores required by Keiyoushi. Drop this
  # override once nixpkgs updates suwayomi-server to >= 2.4.
  suwayomiPackage = pkgs.suwayomi-server.overrideAttrs (
    finalAttrs: _prevAttrs: {
      version = "2.4.2373";
      src = pkgs.fetchurl {
        url = "https://github.com/Suwayomi/Suwayomi-Server/releases/download/v${finalAttrs.version}/Suwayomi-Server-v${finalAttrs.version}.jar";
        hash = "sha256-3QXVI8x4W3rPkMn+rAvITFPV+zr1qyozZTZG4gduUhc=";
      };
    }
  );
in
{
  services.suwayomi-server = {
    enable = true;
    package = suwayomiPackage;
    # Keep the default `suwayomi` user: the upstream NixOS module relies on its
    # home directory matching `dataDir` so Suwayomi finds the generated server.conf.
    group = "users";
    openFirewall = true;

    settings.server = {
      ip = "0.0.0.0";
      port = 4567;

      # Use the bundled WebUI so startup does not depend on fetching frontend
      # assets from GitHub on a headless LAN server.
      webUIChannel = "BUNDLED";
      webUIUpdateCheckInterval = 0.0;
      systemTrayEnabled = false;
      kcefEnabled = false;

      downloadAsCbz = true;
      downloadsPath = "${mangaDir}/downloads";
      localSourcePath = "${mangaDir}/local";
      backupPath = "${mangaDir}/backups";

      # Keep concurrency conservative to avoid triggering anti-bot rate limits
      # on sources like CopyManga.
      autoDownloadNewChapters = false;
      maxSourcesInParallel = 2;
      globalUpdateInterval = 12.0;

      extensionStores = [
        "https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb"
      ];
    };
  };

  systemd.services.suwayomi-server.serviceConfig = {
    # Allow the shared `users` group (Samba / SFTPGo / local user) to manage
    # downloaded CBZ archives and local manga directories.
    UMask = "0002";
    # Prefer interactive directory reads over background chapter downloads.
    IOSchedulingClass = "idle";
  };

  assertions = [
    {
      assertion = config.services.suwayomi-server.settings.server.port != 8080;
      message = "suwayomi-server port must not collide with qbittorrent-nox (8080)";
    }
  ];
}
