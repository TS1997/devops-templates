{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.redis.enable;
  redis = config.services.ts1997.redis;
  servers = lib.optionalAttrs redis.enable (lib.filterAttrs (_: server: server.enable) redis.servers);
in
{
  config = lib.mkMerge [
    { services.ts1997.monitoring.node.exporters.redis.enable = lib.mkDefault (servers != { }); }

    (lib.mkIf enabled {
      services.prometheus.exporters.redis.enable = true;

      # Sockets are 0660 <site user>:<site user>.
      systemd.services.prometheus-redis-exporter.serviceConfig = {
        SupplementaryGroups = lib.mapAttrsToList (_: server: server.user) servers;
        RestrictAddressFamilies = [ "AF_UNIX" ];
      };
    })

    {
      services.ts1997.monitoring.node.scrapeJobs.redis = lib.mkIf enabled {
        port = config.services.prometheus.exporters.redis.port;
        metricsPath = "/scrape";
        targets = lib.mapAttrsToList (name: server: {
          address = "unix://${server.socket}";
          labels.application = name;
        }) servers;
      };
    }
  ];
}
