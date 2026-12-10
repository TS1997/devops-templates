{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.phpfpm.enable;
  phpfpm = config.services.ts1997.phpfpm;
  pools = lib.optionalAttrs phpfpm.enable phpfpm.pools;
  statusPath = "/status";

  scrapeUris = lib.mapAttrsToList (
    name: _: "unix://${config.services.phpfpm.pools.${name}.socket};${statusPath}"
  ) pools;
in
{
  config = lib.mkMerge [
    { services.ts1997.monitoring.node.exporters.phpfpm.enable = lib.mkDefault (pools != { }); }

    (lib.mkIf enabled {
      # Only reachable through the pool socket: nginx sends non-.php paths to index.php.
      services.phpfpm.pools = lib.mapAttrs (_: _: { settings."pm.status_path" = statusPath; }) pools;

      services.prometheus.exporters.php-fpm = {
        enable = true;
        environmentFile = pkgs.writeText "php-fpm-exporter.env" ''
          PHP_FPM_SCRAPE_URI=${lib.concatStringsSep "," scrapeUris}
        '';
        extraFlags = [ "--phpfpm.fix-process-count" ];
      };

      # Pool sockets are 0660 nginx:<site user>.
      systemd.services.prometheus-php-fpm-exporter.serviceConfig = {
        SupplementaryGroups = lib.mapAttrsToList (_: pool: pool.user) pools;
        RestrictAddressFamilies = [ "AF_UNIX" ];
      };

    })

    {
      services.ts1997.monitoring.node.scrapeJobs.phpfpm = lib.mkIf enabled {
        port = config.services.prometheus.exporters.php-fpm.port;
        metricRelabelConfigs = [
          {
            source_labels = [ "pool" ];
            target_label = "application";
          }
          {
            regex = "scrape_uri";
            action = "labeldrop";
          }
        ];
      };
    }
  ];
}
