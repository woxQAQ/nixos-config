_: {
  programs = {
    gnupg.agent = {
      enable = true;
      enableSSHSupport = false;
      settings = {
        default-cache-ttl = 30 * 60; # 30 minutes
        max-cache-ttl = 2 * 60 * 60; # 2 hours
      };
    };
    ssh.startAgent = true;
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
