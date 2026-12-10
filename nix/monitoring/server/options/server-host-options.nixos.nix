{ lib, ... }:
{
  options = {
    address = lib.mkOption {
      type = lib.types.str;
      description = "Address the host's exporters are scraped on.";
    };

    exporters = lib.mkOption {
      type = lib.types.attrsOf lib.types.port;
      default = {
        node = 9100;
      };
      description = "Exporters to scrape (job name to port).";
    };

    applications = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [ ];
      description = "Applications running on the host, see `services.ts1997.monitoring.node.export`.";
    };

    labels = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Extra labels added to every series scraped from the host.";
    };
  };
}
