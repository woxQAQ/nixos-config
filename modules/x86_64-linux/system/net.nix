_:
let
  commonPort = [
    22
    7890
  ];
in
{
  networking = {
    timeServers = [
      "ntp.aliyun.com" # Aliyun NTP Server
      "ntp.tencent.com" # Tencent NTP Server
    ];
    firewall = {
      enable = true;
      allowPing = false;
      allowedTCPPorts = commonPort;
      allowedUDPPorts = commonPort;
    };
    networkmanager.enable = true;
    nftables.enable = true;
  };

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    settings.publish = {
      disable-publishing = false;
      publish-domain = true;
      disable-user-service-publishing = false;
      publish-addresses = true;
    };
  };
}
