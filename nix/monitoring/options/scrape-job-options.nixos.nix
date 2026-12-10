{ lib, ... }:
{
  options = {
    port = lib.mkOption {
      type = lib.types.port;
      description = "Port the exporter listens on.";
    };

    metricsPath = lib.mkOption {
      type = lib.types.str;
      default = "/metrics";
      description = "HTTP path of the metrics endpoint.";
    };

    targets = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            address = lib.mkOption {
              type = lib.types.str;
              description = "Value of the `target` URL parameter (multi-target exporters).";
            };
            labels = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              description = "Extra labels for series of this target.";
            };
          };
        }
      );
      default = [ ];
      description = "Targets of a multi-target exporter (scraped with `?target=`). Empty for a plain exporter.";
    };

    params = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      description = "URL parameters sent with every scrape.";
    };

    interval = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Scrape interval of this job; null uses the server default.";
    };

    metricRelabelConfigs = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [ ];
      description = "Prometheus `metric_relabel_configs` for this job.";
    };
  };
}
