{ lib, username, ... }:
{
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = lib.mkDefault "no";
      X11Forwarding = false;
      AllowUsers = lib.mkDefault [ username ];
    };
  };
  environment.enableAllTerminfo = true;
}
