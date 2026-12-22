{
  lib,
  pkgs,
  ...
}:
{
  programs.gpg = {
    enable = true;
    settings = {
      personal-cipher-preferences = "AES256 AES192 AES";
      personal-digest-preferences = "SHA512 SHA384 SHA256";
      personal-compress-preferences = "ZLIB BZIP2 ZIP Uncompressed";
      default-preference-list = "SHA512 SHA384 SHA256 AES256 AES192 AES ZLIB BZIP2 ZIP Uncompressed";
      cert-digest-algo = "SHA512";
      s2k-digest-algo = "SHA512";
      s2k-cipher-algo = "AES256";
      charset = "utf-8";
      no-comments = true;
      no-emit-version = true;
      no-greeting = true;
      keyid-format = "0xlong";
      list-options = "show-uid-validity";
      verify-options = "show-uid-validity";
      with-fingerprint = true;
      require-cross-certification = true;
      no-symkey-cache = true;
      use-agent = true;
    };
  };

  # On NixOS, modules/x86_64-linux/desktop/security.nix manages gpg-agent via
  # systemd user units. On macOS, Home Manager owns gpg-agent so pinentry_mac
  # and cache TTLs are declared without duplicate launchd agents.
  services.gpg-agent = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    enableSshSupport = false;
    defaultCacheTtl = 30 * 60; # 30 minutes
    maxCacheTtl = 2 * 60 * 60; # 2 hours
    pinentry.package = pkgs.pinentry_mac;
    enableBashIntegration = true;
    enableZshIntegration = true;
    enableNushellIntegration = true;
  };
}
