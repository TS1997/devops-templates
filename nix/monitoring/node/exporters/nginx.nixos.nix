{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.nginx.enable;
  nginxlogPort = config.services.prometheus.exporters.nginxlog.port;

  # Combined format plus server name and request time; fail2ban's nginx filters still match it.
  logFormat = ''$remote_addr - $remote_user [$time_local] "$request" $status $body_bytes_sent "$http_referer" "$http_user_agent" "$server_name" $request_time'';

  domainApps = lib.filter (app: app.domain != "") cfg.applications;
  escapeRegex = lib.replaceStrings [ "." ] [ "\\." ];
in
{
  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node.exporters.nginx.enable = lib.mkDefault config.services.nginx.enable;
    }

    (lib.mkIf enabled {
      services.nginx = {
        statusPage = true;
        appendHttpConfig = ''
          log_format ts1997 '${logFormat}';
          access_log /var/log/nginx/access.log ts1997;
        '';
      };

      services.prometheus.exporters.nginx.enable = true;

      services.prometheus.exporters.nginxlog = {
        enable = true;
        settings.namespaces = [
          {
            name = "vhosts";
            metrics_override.prefix = "nginx_vhost";
            format = logFormat;
            source.files = [ "/var/log/nginx/access.log" ];
            # Plus the Apdex limits in use, so they can be read from the histogram.
            histogram_buckets = lib.sort lib.lessThan (
              lib.unique (
                [
                  0.025
                  0.05
                  0.1
                  0.25
                  0.5
                  1.0
                  2.5
                  5.0
                  10.0
                  30.0
                ]
                ++ lib.concatMap (app: [
                  (app.apdex.threshold * 1.0)
                  (app.apdex.threshold * 4.0)
                ]) cfg.applications
              )
            );
            relabel_configs = [
              {
                target_label = "application";
                from = "server_name";
                matches =
                  map (app: {
                    regexp = "^(www\\.)?${escapeRegex app.domain}$";
                    replacement = app.name;
                  }) domainApps
                  ++ [
                    {
                      regexp = ".*";
                      replacement = "other";
                    }
                  ];
              }
            ];
          }
        ];
      };

      systemd.services.prometheus-nginxlog-exporter.serviceConfig.SupplementaryGroups = [
        config.services.nginx.group
      ];

    })

    {
      services.ts1997.monitoring.node.scrapeJobs = lib.mkIf enabled {
        nginx.port = config.services.prometheus.exporters.nginx.port;
        nginxlog = {
          port = nginxlogPort;
          # The summaries duplicate the histograms.
          metricRelabelConfigs = [
            {
              source_labels = [ "__name__" ];
              regex = "nginx_vhost_http_(response_time_seconds|upstream_.*|request_size_bytes)";
              action = "drop";
            }
            # Scanners send arbitrary methods; keep the label bounded.
            {
              source_labels = [ "method" ];
              regex = "GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS";
              target_label = "__tmp_known_method";
              replacement = "1";
            }
            {
              source_labels = [
                "__tmp_known_method"
                "method"
              ];
              regex = ";.+";
              target_label = "method";
              replacement = "other";
            }
            {
              regex = "__tmp_known_method";
              action = "labeldrop";
            }
          ];
        };
      };
    }
  ];
}
