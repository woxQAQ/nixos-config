{ pkgs, ... }: {
  programs = {
    gnupg.agent = {
      enable = true;
      enableSSHSupport = false;
      settings = {
        default-cache-ttl = 30 * 60; # 30 minutes
        max-cache-ttl = 2 * 60 * 60; # 2 hours
      };
    };
    ssh = {
      startAgent = true;
      # Wayland-only hosts have xserver.enable = false, which otherwise makes
      # NixOS export SSH_ASKPASS="" and break confirm-constrained ssh-add keys.
      enableAskPassword = true;
      askPassword = "${pkgs.gcr_4}/libexec/gcr4-ssh-askpass";
    };
  };
  services.gnome = {
    gcr-ssh-agent.enable = false;
    gnome-keyring = {
      enable = true;
    };
  };
  services.openssh.settings = {
    PermitRootLogin = "no";
    X11Forwarding = false;
  };
  security.polkit.enable = true;
}
