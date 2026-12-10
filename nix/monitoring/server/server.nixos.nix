{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  grafanaPort = config.services.grafana.settings.server.http_port;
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

  # Prometheus, Grafana and the blackbox exporter on this host.
  metaScrapeConfigs =
    lib.mapAttrsToList
      (job: port: {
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
      })
      {
        prometheus = config.services.prometheus.port;
        grafana = grafanaPort;
        blackbox-exporter = config.services.prometheus.exporters.blackbox.port;
      };

  # HTTP checks of all applications, from the monitoring server.
  probedApplications = lib.concatLists (
    lib.mapAttrsToList (
      server: host:
      map (app: app // { inherit server; }) (
        lib.filter (app: (app.probe.url or "") != "") host.applications
      )
    ) cfg.hosts
  );

  blackboxModule =
    codes: if codes == [ ] then "http_2xx" else "http_${lib.concatMapStringsSep "_" toString codes}";

  blackboxConfig = (pkgs.formats.yaml { }).generate "blackbox.yml" {
    modules = lib.listToAttrs (
      map (
        codes:
        lib.nameValuePair (blackboxModule codes) {
          prober = "http";
          timeout = "10s";
          http = {
            preferred_ip_protocol = "ip4";
            follow_redirects = true;
            valid_status_codes = codes;
          };
        }
      ) (lib.unique ([ [ ] ] ++ map (app: app.probe.validStatusCodes) probedApplications))
    );
  };

  blackboxAddress = "127.0.0.1:${toString config.services.prometheus.exporters.blackbox.port}";

  blackboxScrapeConfig = {
    job_name = "blackbox";
    scrape_interval = "60s";
    scrape_timeout = "15s";
    metrics_path = "/probe";
    static_configs =
      map (app: {
        targets = [ app.probe.url ];
        labels = {
          inherit (app)
            server
            environment
            framework
            ;
          application = app.name;
          __param_module = blackboxModule app.probe.validStatusCodes;
        };
      }) probedApplications
      ++ [
        {
          targets = [ "https://${cfg.domain}/api/health" ];
          labels = {
            server = hostName;
            environment = "production";
            framework = "grafana";
            application = "grafana";
            __param_module = "http_2xx";
          };
        }
      ];
    relabel_configs = [
      {
        source_labels = [ "__address__" ];
        target_label = "__param_target";
      }
      {
        source_labels = [ "__param_target" ];
        target_label = "instance";
      }
      {
        target_label = "__address__";
        replacement = blackboxAddress;
      }
    ];
  };

  # "Node Exporter Full", https://grafana.com/grafana/dashboards/1860
  nodeExporterFullDashboard = pkgs.fetchurl {
    url = "https://grafana.com/api/dashboards/1860/revisions/46/download";
    hash = "sha256-5Y3cXcU11MkB+U2pZIvD49Wue2946Y4YW86LKJlhzqM=";
  };

  dashboards = pkgs.runCommand "grafana-dashboards" { } ''
    mkdir $out
    cp ${nodeExporterFullDashboard} $out/node-exporter-full.json
    cp ${./dashboards}/*.json $out/
  '';

  recordingRules = (pkgs.formats.yaml { }).generate "recording-rules.yml" {
    groups = [ (import ./rules/recording.nix) ];
  };
in
{
  options.services.ts1997.monitoring.server = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/server-options.nixos.nix ];
    };
    default = { };
    description = "Central monitoring server (Prometheus, Alertmanager and Grafana).";
  };

  config = lib.mkIf cfg.enable {
    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      retentionTime = cfg.retentionTime;
      globalConfig.scrape_interval = cfg.scrapeInterval;

      scrapeConfigs = map scrapeConfig exporterNames ++ [ blackboxScrapeConfig ] ++ metaScrapeConfigs;
      ruleFiles = [ recordingRules ];

      exporters.blackbox = {
        enable = true;
        listenAddress = "127.0.0.1";
        configFile = blackboxConfig;
      };
    };

    services.grafana = {
      enable = true;
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = 3000;
          inherit (cfg) domain;
          root_url = "https://${cfg.domain}/";
        };
        security = {
          admin_password = "$__file{${cfg.grafana.adminPasswordFile}}";
          secret_key = "$__file{${cfg.grafana.secretKeyFile}}";
          cookie_secure = true;
        };
        dashboards.default_home_dashboard_path = "${dashboards}/overview.json";
        analytics = {
          reporting_enabled = false;
          check_for_updates = false;
          check_for_plugin_updates = false;
        };
      };

      provision = {
        enable = true;
        datasources.settings.datasources = [
          {
            name = "Prometheus";
            type = "prometheus";
            url = "http://127.0.0.1:${toString config.services.prometheus.port}";
            isDefault = true;
          }
        ];
        dashboards.settings.providers = [
          {
            name = "default";
            options.path = dashboards;
          }
        ];
      };
    };

    services.nginx = {
      enable = true;
      virtualHosts.${cfg.domain} = {
        enableACME = true;
        forceSSL = true;
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString grafanaPort}";
          proxyWebsockets = true;
          recommendedProxySettings = true;
        };
      };
    };
  };
}
