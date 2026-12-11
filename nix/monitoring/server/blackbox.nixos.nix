{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  hostName = config.networking.hostName;

  # HTTP checks of all applications, from the monitoring server.
  probedApplications = lib.concatLists (
    lib.mapAttrsToList (
      server: host:
      map (app: app // { inherit server; }) (lib.filter (app: app.probe.url != "") host.applications)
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
in
{
  config = lib.mkIf cfg.enable {
    services.prometheus = {
      exporters.blackbox = {
        enable = true;
        listenAddress = "127.0.0.1";
        configFile = blackboxConfig;
      };

      scrapeConfigs = [
        {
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
            # Grafana's own health, behind the GrafanaDown alert.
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
        }
      ];
    };
  };
}
