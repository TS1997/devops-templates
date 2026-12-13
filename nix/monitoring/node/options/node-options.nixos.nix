{
  config,
  lib,
  nixosConfig,
  util,
  ...
}:
let
  phpfpm = nixosConfig.services.ts1997.phpfpm;
  redis = nixosConfig.services.ts1997.redis;

  # Exporters and whether they're enabled by default: cadvisor always, the others when their service runs.
  exporterDefaults = {
    nginx = nixosConfig.services.nginx.enable;
    phpfpm = phpfpm.enable && phpfpm.pools != { };
    mysqld = nixosConfig.services.mysql.enable;
    postgres = nixosConfig.services.postgresql.enable;
    redis = redis.enable && lib.any (server: server.enable) (lib.attrValues redis.servers);
    cadvisor = true;
  };

  # Log formats for application logs.
  logFormat = lib.types.enum [
    "plain"
    "json"
    "monolog"
    "php"
    "docker"
  ];
in
{
  options = {
    enable = lib.mkEnableOption "Host metrics (node exporter) for the central monitoring server";

    allowFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "203.0.113.10"
        "2001:db8::10"
      ];
      description = "IPv4 or IPv6 addresses allowed to reach the exporter and Alloy ports, usually the monitoring server.";
    };

    probeFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = config.allowFrom;
      defaultText = lib.literalExpression "allowFrom";
      example = [ "203.0.113.10" ];
      description = ''
        Addresses whose requests skip basic auth on this host's sites, so the monitoring server's HTTP
        checks see the real status code. Set it when the checks come from elsewhere than the scrapes;
        `[ ]` turns the bypass off.
      '';
    };

    extraApplications = lib.mkOption {
      type = lib.types.listOf (
        util.submodule {
          imports = [ ./node-application-options.nixos.nix ];
        }
      );
      default = [ ];
      description = "Applications that aren't defined app services, added to the application inventory.";
    };

    logs = {
      enable = lib.mkEnableOption "Shipping logs to the monitoring server with Grafana Alloy";

      url = lib.mkOption {
        type = lib.types.str;
        example = "https://monitoring.example.com/loki/api/v1/push";
        description = "Loki push URL on the monitoring server.";
      };

      passwordFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the push password (user `alloy`), the same as the server's `logs.passwordFile`.";
      };

      slowQueryThreshold = lib.mkOption {
        type = lib.types.nullOr lib.types.number;
        default = 2;
        description = "Log MySQL and PostgreSQL queries slower than this many seconds; null leaves the database settings alone.";
      };

      fileFormats = lib.mkOption {
        type = lib.types.attrsOf logFormat;
        default = { };
        description = "Override the format of an already collected application file by its exact absolute filename, without adding a second reader.";
      };

      extraFiles = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              path = lib.mkOption { type = lib.types.str; };
              application = lib.mkOption { type = lib.types.str; };
              component = lib.mkOption { type = lib.types.str; };
              format = lib.mkOption {
                type = logFormat;
                default = "plain";
              };
            };
          }
        );
        default = [ ];
        description = "Additional non-overlapping file targets. Use monolog or php only for dedicated timestamp-prefixed writers; docker is the JSON-file driver envelope.";
      };

      hiddenPaths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "/var/lib/myapp/secrets" ];
        description = "Paths hidden from Alloy, which can read every file; anything holding secrets. Missing paths are ignored. Secret stores and the sites' .env files are added by default.";
      };
    };

    textfileDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/ts1997-monitoring/textfile";
      readOnly = true;
      description = ''
        Directory read by the node exporter textfile collector. Other modules write
        `<name>.prom` files here (atomically: write a temp file, then rename).
      '';
    };

    exporters = lib.mapAttrs (
      name: default:
      lib.mkOption {
        type = lib.types.submodule {
          options.enable = lib.mkEnableOption "The ${name} exporter" // {
            inherit default;
          };
        };
        default = { };
        description = "The ${name} exporter.";
      }
    ) exporterDefaults;

    scrapeJobs = lib.mkOption {
      type = lib.types.attrsOf (
        util.submodule {
          imports = [ ../../options/scrape-job-options.nixos.nix ];
        }
      );
      default = { };
      internal = true;
      description = "Exporters on this host, keyed by Prometheus job name; filled in by the exporter modules.";
    };

    applications = lib.mkOption {
      type = lib.types.listOf (
        util.submodule {
          imports = [ ../../options/inventory-application-options.nixos.nix ];
        }
      );
      readOnly = true;
      internal = true;
      description = "All monitored applications on this host (sites and extra applications), read by the exporter modules.";
    };

    export = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      description = "What this host exposes to the monitoring server (exporter ports, applications); read by `lib.monitoring.hostsFrom`.";
    };
  };
}
