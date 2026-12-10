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

  exporterNames = lib.unique (
    lib.concatMap (host: lib.attrNames host.exporters) (lib.attrValues cfg.hosts)
  );

  scrapeConfig = exporter: {
    job_name = exporter;
    static_configs = lib.mapAttrsToList (name: host: {
      targets = [ "${host.address}:${toString host.exporters.${exporter}}" ];
      labels = host.labels // {
        instance = name;
        server = name;
      };
    }) (lib.filterAttrs (_: host: host.exporters ? ${exporter}) cfg.hosts);
  };

  # "Node Exporter Full", https://grafana.com/grafana/dashboards/1860
  nodeExporterFullDashboard = pkgs.fetchurl {
    url = "https://grafana.com/api/dashboards/1860/revisions/46/download";
    hash = "sha256-5Y3cXcU11MkB+U2pZIvD49Wue2946Y4YW86LKJlhzqM=";
  };

  dashboards = pkgs.runCommand "grafana-dashboards" { } ''
    mkdir $out
    cp ${nodeExporterFullDashboard} $out/node-exporter-full.json
    cp ${./dashboards/overview.json} $out/overview.json
  '';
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

      scrapeConfigs = map scrapeConfig exporterNames;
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
