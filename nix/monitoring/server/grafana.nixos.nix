{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  grafanaPort = config.services.grafana.settings.server.http_port;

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
in
{
  config = lib.mkIf cfg.enable {
    services.grafana = {
      enable = true;
      declarativePlugins =
        with pkgs.grafanaPlugins;
        [
          prometheus
          grafana-metricsdrilldown-app
        ]
        ++ lib.optionals cfg.logs.enable [
          loki
          grafana-lokiexplore-app
        ];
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
        plugins.plugin_admin_enabled = false;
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
            editable = false;
            jsonData.timeInterval = cfg.scrapeInterval;
          }
        ];
        dashboards.settings.providers = [
          {
            name = "default";
            allowUiUpdates = false;
            options.path = dashboards;
          }
        ];
      };
    };

    networking.firewall.allowedTCPPorts = [
      80
      443
    ];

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
