{ lib, util, ... }:
{
  options = {
    enable = lib.mkEnableOption "The central monitoring server (Prometheus, Alertmanager and Grafana)";

    domain = lib.mkOption {
      type = lib.types.str;
      example = "monitoring.example.com";
      description = "Domain Grafana is served on, through nginx with ACME.";
    };

    retentionTime = lib.mkOption {
      type = lib.types.str;
      default = "1y";
      description = "How long Prometheus keeps metrics.";
    };

    retentionSize = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[0-9]+(B|KB|MB|GB|TB|PB|EB)");
      default = null;
      example = "40GB";
      description = ''
        Maximum size of Prometheus' blocks; the oldest are deleted first, so history can be shorter
        than `retentionTime`. Not a filesystem quota: leave room for the WAL, compaction, Loki and the OS.
      '';
    };

    scrapeInterval = lib.mkOption {
      type = lib.types.str;
      default = "30s";
      description = "Default Prometheus scrape interval.";
    };

    hosts = lib.mkOption {
      type = lib.types.attrsOf (
        util.submodule {
          imports = [ ./server-host-options.nixos.nix ];
        }
      );
      default = { };
      description = ''
        Hosts to scrape, keyed by the name used as `instance` and `server` label.
        Usually generated with `lib.monitoring.hostsFrom`.
      '';
    };

    grafana = {
      adminPasswordFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the Grafana admin password, readable by the grafana user.";
      };

      secretKeyFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the Grafana secret key, readable by the grafana user.";
      };
    };

    logs = {
      enable = lib.mkEnableOption "Loki, receiving logs from the hosts' Alloy agents at https://<domain>/loki/api/v1/push";

      retention = lib.mkOption {
        type = lib.types.str;
        default = "14d";
        description = "How long Loki keeps logs.";
      };

      passwordFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the password the hosts push logs with (user `alloy`); the same file as the hosts' `node.logs.passwordFile`.";
      };
    };
  };
}
