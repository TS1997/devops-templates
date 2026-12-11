{ lib, util, ... }:
{
  options = {
    address = lib.mkOption {
      type = lib.types.str;
      description = "Address the host's exporters are scraped on.";
    };

    exporters = lib.mkOption {
      type = lib.types.attrsOf (
        util.submodule {
          imports = [ ../../options/scrape-job-options.nixos.nix ];
        }
      );
      default = {
        node.port = 9100;
      };
      description = "Exporters to scrape, keyed by job name.";
    };

    applications = lib.mkOption {
      type = lib.types.listOf (
        util.submodule {
          imports = [ ../../options/inventory-application-options.nixos.nix ];
        }
      );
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
