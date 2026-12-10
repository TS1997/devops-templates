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

    export = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      description = "What this host exposes to the monitoring server (exporter ports, applications); read by `lib.monitoring.hostsFrom`.";
    };
  };
}
