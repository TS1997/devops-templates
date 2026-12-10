{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.postgres.enable;
in
{
  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node.exporters.postgres.enable =
        lib.mkDefault config.services.postgresql.enable;
    }

    (lib.mkIf enabled {
      services.prometheus.exporters.postgres = {
        enable = true;
        runAsLocalSuperUser = true;
      };

      # For ad-hoc query analysis in psql; not exported (query ids churn, SQL doesn't belong in labels).
      services.postgresql.settings.shared_preload_libraries = [ "pg_stat_statements" ];
      systemd.services.postgresql-setup.script = lib.mkAfter ''
        psql -d postgres -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements'
      '';

    })

    {
      services.ts1997.monitoring.node.scrapeJobs.postgres = lib.mkIf enabled {
        port = config.services.prometheus.exporters.postgres.port;
      };
    }
  ];
}
