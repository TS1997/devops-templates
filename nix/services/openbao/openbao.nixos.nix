{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  cfg = config.services.ts1997.openbao;
  socket = "/run/openbao/openbao.sock";
  auditLog = "/var/log/openbao/audit.log";
  autoUnseal = cfg.autoUnseal.keyFile != null;
in
{
  options.services.ts1997.openbao = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/openbao-options.base.nix ];
    };
    default = { };
    description = "OpenBao service configuration.";
  };

  # Without autoUnseal, run `bao operator unseal` after every (re)start; nixpkgs never restarts it on switch.
  config = lib.mkIf cfg.enable {
    services.openbao = {
      enable = true;
      package = cfg.package;
      plugins = [ pkgs.openbaoPlugins.auth-github ];
      settings = {
        inherit (cfg) ui;
        audit = [
          {
            file.local-audit = {
              description = "Private local audit log";
              options = {
                file_path = auditLog;
                mode = "0600";
              };
            };
          }
        ];
        seal = lib.mkIf autoUnseal {
          static = {
            current_key_id = cfg.autoUnseal.keyId;
            current_key = "file:///run/credentials/openbao.service/unseal-key";
          };
        };
        api_addr = "https://${cfg.domain}";
        cluster_addr = "https://127.0.0.1:8201";
        storage.raft.path = "/var/lib/openbao";
        listener = {
          # TLS terminates in nginx.
          tcp = {
            type = "tcp";
            address = "127.0.0.1:${toString cfg.port}";
            tls_disable = true;
          };
          # For `bao` as root on the host, see BAO_ADDR below.
          unix = {
            type = "unix";
            address = socket;
          };
        };
      };
    };

    systemd.services.openbao.serviceConfig = {
      LogsDirectory = "openbao";
      LogsDirectoryMode = "0700";
      # DynamicUser can't read root-owned secrets, so hand the key over as a systemd credential.
      LoadCredential = lib.mkIf autoUnseal [ "unseal-key:${cfg.autoUnseal.keyFile}" ];
    };

    services.logrotate.settings.openbao = {
      files = [ auditLog ];
      frequency = "daily";
      rotate = 30;
      compress = true;
      delaycompress = true;
      missingok = true;
      nocreate = true;
      postrotate = "${pkgs.systemd}/bin/systemctl kill -s HUP --kill-whom=main openbao.service";
    };

    environment.systemPackages = [ cfg.package ];
    environment.variables.BAO_ADDR = "unix://${socket}";

    networking.firewall.allowedTCPPorts = [
      80
      443
    ];

    services.nginx = {
      enable = true;
      virtualHosts.${cfg.domain} = {
        enableACME = true;
        forceSSL = true;
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString cfg.port}";
          recommendedProxySettings = true;
        };
      };
    };
  };
}
