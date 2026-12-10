{
  config,
  lib,
  pkgs,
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
  '';
in
{
  options.services.ts1997.monitoring.server = {
    enable = lib.mkEnableOption "The central monitoring server (Prometheus, Alertmanager and Grafana)";

    domain = lib.mkOption {
      type = lib.types.str;
      example = "monitoring.example.com";
      description = "Domain Grafana is served on, through nginx with ACME.";
    };

    retentionTime = lib.mkOption {
      type = lib.types.str;
      default = "1y";
      description = "How long Prometheus keeps metrics.";
    };

    scrapeInterval = lib.mkOption {
      type = lib.types.str;
      default = "30s";
      description = "Default Prometheus scrape interval.";
    };

    hosts = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            address = lib.mkOption {
              type = lib.types.str;
              description = "Address the host's exporters are scraped on.";
            };

            exporters = lib.mkOption {
              type = lib.types.attrsOf lib.types.port;
              default = {
                node = 9100;
              };
              description = "Exporters to scrape (job name to port).";
            };

            applications = lib.mkOption {
              type = lib.types.listOf lib.types.attrs;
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
      );
      default = { };
      description = ''
        Hosts to scrape, keyed by the name used as `instance` and `server` label.
        Usually generated with `lib.monitoring.hostsFrom`.
      '';
    };

    grafana = {
      adminPasswordFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the Grafana admin password, readable by the grafana user.";
      };

      secretKeyFile = lib.mkOption {
        type = lib.types.str;
        description = "File with the Grafana secret key, readable by the grafana user.";
      };
    };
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
