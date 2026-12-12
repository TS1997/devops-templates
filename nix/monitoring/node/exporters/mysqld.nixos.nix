{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.mysqld.enable;
  inherit (config.services.prometheus.exporters.mysqld) port user;

  # mysqld_exporter's default collectors.
  defaultCollectors = [
    "global_status"
    "global_variables"
    "slave_status"
    "info_schema.innodb_cmp"
    "info_schema.innodb_cmpmem"
    "info_schema.query_response_time"
  ];
in
{
  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node.exporters.mysqld.enable =
        lib.mkDefault config.services.mysql.enable;
    }

    (lib.mkIf enabled {
      # Socket authentication maps the exporter's system user to the database user of the same name.
      services.prometheus.exporters.mysqld = {
        enable = true;
        configFile = pkgs.writeText "mysqld-exporter.cnf" ''
          [client]
          user=${user}
          socket=/run/mysqld/mysqld.sock
        '';
        extraFlags = [ "--collect.info_schema.tables" ];
      };

      services.mysql.ensureUsers = [
        {
          name = user;
          # REFERENCES makes every table visible to info_schema.tables without granting row reads.
          ensurePermissions."*.*" =
            if lib.getName config.services.mysql.package == lib.getName pkgs.mariadb then
              "PROCESS, SLAVE MONITOR, REFERENCES"
            else
              "PROCESS, REPLICATION CLIENT, REFERENCES";
        }
      ];
    })

    # Table sizes are slow to query on servers with many tables, so they get their own job.
    {
      services.ts1997.monitoring.node.scrapeJobs = lib.mkIf enabled {
        mysqld = {
          inherit port;
          params."collect[]" = defaultCollectors;
        };
        mysqld-tables = {
          inherit port;
          params."collect[]" = [ "info_schema.tables" ];
          interval = "5m";
        };
      };
    }
  ];
}
