{ lib, util, ... }:
{
  options = {
    enable = lib.mkEnableOption "Host metrics (node exporter) for the central monitoring server";

    allowFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "203.0.113.10" ];
      description = "IPv4 addresses allowed to scrape the exporters, usually the monitoring server.";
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

    textfileDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/ts1997-monitoring/textfile";
      readOnly = true;
      description = ''
        Directory read by the node exporter textfile collector. Other modules write
        `<name>.prom` files here (atomically: write a temp file, then rename).
      '';
    };

    exporters = lib.genAttrs [ "nginx" "phpfpm" "mysqld" "postgres" "redis" "cadvisor" ] (
      name:
      lib.mkOption {
        type = lib.types.submodule {
          options.enable = lib.mkEnableOption "the ${name} exporter (defaults to whether the service runs on the host)";
        };
        default = { };
        description = "The ${name} exporter.";
      }
    );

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
