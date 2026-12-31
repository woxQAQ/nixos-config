{
  config,
  lib,
  username,
  ...
}:
let
  cfg = config.services.samba;
in
{
  services = {
    samba = {
      enable = true;
      openFirewall = true;
      settings = {
        global = {
          workgroup = "WORKGROUP";
          "server string" = "selfcloud";

          "server min protocol" = "SMB3";
          "server max protocol" = "SMB3";
          "client min protocol" = "SMB3";
          "use sendfile" = "yes";

          "store dos attributes" = "no";
          "map archive" = "no";
          "map hidden" = "no";
          "map system" = "no";

          "create mask" = "0644";
          "directory mask" = "0755";
          "force user" = username;
          "force group" = "users";
          "security" = "user";

          "inherit permissions" = "yes";
          "map to guest" = "never";
          "guest account" = "nobody";
        };
        "videos" = {
          path = "/mnt/data/1000/videos";
          browseable = "yes";
          "read only" = "no";
          "valid users" = username;
          "oplocks" = "yes";
        };
        "data" = {
          path = "/mnt/data/1000/data";
          browseable = "yes";
          "read only" = "no";
          "valid users" = username;
          "oplocks" = "yes";
        };
        "manga" = {
          path = "/mnt/data/1000/manga";
          browseable = "yes";
          "read only" = "no";
          "valid users" = username;
          "oplocks" = "yes";
        };
      };
    };
    samba-wsdd = {
      inherit (cfg) enable openFirewall;
    };
    # Keep selfcloud.local available to monitoring even without SMB.
    avahi = {
      enable = true;
      openFirewall = true;
      settings.publish = {
        disable-publishing = false;
        publish-domain = true;
        publish-addresses = true;
      };
      extraServiceFiles.smb = lib.mkIf cfg.enable /* xml */ ''
        <?xml version="1.0" standalone='no'?>
        <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
        <service-group>
          <name replace-wildcards="yes">%h</name>
          <service>
            <type>_smb._tcp</type>
            <port>445</port>
          </service>
          <service>
            <type>_device-info._tcp</type>
            <port>0</port>
            <txt-record>model=Xserve</txt-record>
          </service>
        </service-group>
      '';
    };
  };
}
