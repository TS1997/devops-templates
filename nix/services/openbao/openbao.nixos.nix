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
  sso = cfg.github != null;
  dexPort = 5556;
  backupDir = "/var/backup/openbao";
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
            socket_mode = "600";
            # Break-glass root generation with the recovery shares, only for root on the host.
            disable_unauthed_generate_root_endpoints = false;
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

    assertions = [
      {
        assertion = !cfg.backup || autoUnseal;
        message = "services.ts1997.openbao.backup restarts OpenBao, so it needs autoUnseal.";
      }
    ];

    services.ts1997.restic.jobs.openbao = lib.mkIf cfg.backup { paths = [ backupDir ]; };
    services.restic.backups.openbao = lib.mkIf cfg.backup {
      # Raft files are only consistent while OpenBao is stopped; the static seal unseals it on start.
      backupPrepareCommand = ''
        #!${pkgs.runtimeShell}
        set -euo pipefail
        rm -rf ${backupDir}
        install -d -m 0700 ${backupDir}
        trap 'systemctl start openbao.service' EXIT
        systemctl stop openbao.service
        cp -a /var/lib/openbao/. ${backupDir}/
      '';
      backupCleanupCommand = "rm -rf ${backupDir}";
    };

    # GitHub's OAuth isn't OIDC, so Dex bridges it and admits only the configured team.
    services.dex = lib.mkIf sso {
      enable = true;
      inherit (cfg.github) environmentFile;
      settings = {
        issuer = "https://${cfg.domain}/dex";
        storage.type = "memory";
        web.http = "127.0.0.1:${toString dexPort}";
        oauth2.skipApprovalScreen = true;
        connectors = [
          {
            type = "github";
            id = "github";
            name = "GitHub";
            config = {
              clientID = "$GITHUB_CLIENT_ID";
              clientSecret = "$GITHUB_CLIENT_SECRET";
              redirectURI = "https://${cfg.domain}/dex/callback";
              orgs = [
                {
                  name = cfg.github.organization;
                  teams = [ cfg.github.team ];
                }
              ];
              teamNameField = "slug";
            };
          }
        ];
        staticClients = [
          {
            id = "openbao";
            name = "OpenBao";
            secretEnv = "OPENBAO_OIDC_CLIENT_SECRET";
            redirectURIs = [
              "https://${cfg.domain}/ui/vault/auth/oidc/oidc/callback"
              "http://localhost:8250/oidc/callback"
            ];
          }
        ];
      };
    };
    systemd.services.dex.environment.DEX_EXPAND_ENV = lib.mkIf sso "1";

    environment.systemPackages = [
      cfg.package
      (pkgs.callPackage ../../pkgs/openbao-generate-root.nix { })
    ];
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
        locations."/dex/" = lib.mkIf sso {
          proxyPass = "http://127.0.0.1:${toString dexPort}";
          recommendedProxySettings = true;
        };
      };
    };
  };
}
