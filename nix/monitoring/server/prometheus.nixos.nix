{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  hostName = config.networking.hostName;

  exporterNames = lib.unique (
    lib.concatMap (host: lib.attrNames host.exporters) (lib.attrValues cfg.hosts)
  );

  hostsWith = exporter: lib.filterAttrs (_: host: host.exporters ? ${exporter}) cfg.hosts;

  # Multi-target exporters get `?target=` from the target address and are scraped on
  # the exporter address, carried in a temporary label.
  multiTargetRelabelConfigs = [
    {
      source_labels = [
        "__exporter_address"
        "__address__"
      ];
      regex = ".+;(.+)";
      target_label = "__param_target";
    }
    {
      source_labels = [ "__exporter_address" ];
      regex = "(.+)";
      target_label = "__address__";
    }
  ];

  scrapeConfig =
    exporter:
    let
      hosts = hostsWith exporter;
      jobs = lib.mapAttrsToList (_: host: host.exporters.${exporter}) hosts;
      first = lib.head jobs;
    in
    {
      job_name = exporter;
      static_configs = lib.concatLists (
        lib.mapAttrsToList (
          name: host:
          let
            job = host.exporters.${exporter};
            address = "${host.address}:${toString job.port}";
            labels = host.labels // {
              instance = name;
              server = name;
              __metrics_path__ = job.metricsPath;
            };
          in
          if job.targets == [ ] then
            [
              {
                targets = [ address ];
                inherit labels;
              }
            ]
          else
            map (target: {
              targets = [ target.address ];
              labels = labels // target.labels // { __exporter_address = address; };
            }) job.targets
        ) hosts
      );
      relabel_configs = lib.optionals (lib.any (job: job.targets != [ ]) jobs) multiTargetRelabelConfigs;
      metric_relabel_configs = lib.unique (lib.concatMap (job: job.metricRelabelConfigs) jobs);
    }
    // lib.optionalAttrs (first.params != { }) { inherit (first) params; }
    // lib.optionalAttrs (first.interval != null) { scrape_interval = first.interval; };

  metaScrapeConfig = job: port: {
    job_name = job;
    static_configs = [
      {
        targets = [ "127.0.0.1:${toString port}" ];
        labels = {
          instance = hostName;
          server = hostName;
        };
      }
    ];
  };

  # The monitoring stack on this host.
  metaScrapeConfigs =
    lib.mapAttrsToList metaScrapeConfig {
      prometheus = config.services.prometheus.port;
      grafana = config.services.grafana.settings.server.http_port;
      blackbox-exporter = config.services.prometheus.exporters.blackbox.port;
    }
    ++ [ (metaScrapeConfig "alertmanager" config.services.prometheus.alertmanager.port) ]
    ++ lib.optional cfg.logs.enable (
      metaScrapeConfig "loki" config.services.loki.configuration.server.http_listen_port
    );

  rulesFile = name: groups: (pkgs.formats.yaml { }).generate "${name}.yml" { inherit groups; };
in
{
  config = lib.mkIf cfg.enable {
    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      retentionTime = cfg.retentionTime;
      globalConfig.scrape_interval = cfg.scrapeInterval;

      scrapeConfigs = lib.mkMerge [
        (map scrapeConfig exporterNames)
        (lib.mkAfter metaScrapeConfigs)
      ];

      ruleFiles = [
        (rulesFile "recording-rules" [ (import ./rules/recording.nix) ])
        (rulesFile "alerts" [
          (import ./rules/node.nix)
          (import ./rules/meta.nix)
        ])
      ];
    };
  };
}
