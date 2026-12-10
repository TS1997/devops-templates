{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  server = config.services.ts1997.monitoring.server;
  cfg = config.services.ts1997.monitoring.alerting;
  alertmanagerPort = toString config.services.prometheus.alertmanager.port;
  hostName = config.networking.hostName;

  # Alertmanager runs as a DynamicUser, so secrets come in via LoadCredential.
  credential = name: "/run/credentials/alertmanager.service/${name}";

  alertRules.groups = [
    (import ./rules/node.nix)
    (import ./rules/meta.nix)
  ];
in
{
  options.services.ts1997.monitoring.alerting = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/alerting-options.nixos.nix ];
    };
    default = { };
    description = "Alert rules and Alertmanager notifications of the monitoring server.";
  };

  config = lib.mkIf server.enable {
    services.prometheus = {
      ruleFiles = [ ((pkgs.formats.yaml { }).generate "alerts.yml" alertRules) ];

      alertmanagers = [
        { static_configs = [ { targets = [ "127.0.0.1:${alertmanagerPort}" ]; } ]; }
      ];

      scrapeConfigs = [
        {
          job_name = "alertmanager";
          static_configs = [
            {
              targets = [ "127.0.0.1:${alertmanagerPort}" ];
              labels = {
                instance = hostName;
                server = hostName;
              };
            }
          ];
        }
      ];

      alertmanager = {
        enable = true;
        listenAddress = "127.0.0.1";
        # Single instance; don't open the HA gossip port.
        extraFlags = [ "--cluster.listen-address=" ];
        configuration = {
          route = {
            receiver = "default";
            group_by = [
              "alertname"
              "server"
            ];
            repeat_interval = "12h";
            routes = [
              {
                matchers = [ ''alertname="Watchdog"'' ];
                receiver = if cfg.deadMansSwitch.urlFile != null then "dead-mans-switch" else "none";
                group_wait = "0s";
                group_interval = "1m";
                repeat_interval = "5m";
              }
              # Dashboard only.
              {
                matchers = [ ''severity="info"'' ];
                receiver = "none";
              }
            ];
          };
          receivers = [
            { name = "none"; }
            {
              name = "default";
              slack_configs = lib.optional (cfg.slack.webhookFile != null) {
                api_url_file = credential "slack-webhook";
                send_resolved = true;
                title = "[{{ .Status | toUpper }}] {{ .CommonLabels.alertname }} on {{ .CommonLabels.server }}";
                title_link = "https://${server.domain}/";
                text = ''
                  {{ range .Alerts }}{{ .Annotations.summary }}
                  {{ end }}'';
              };
            }
          ]
          ++ lib.optional (cfg.deadMansSwitch.urlFile != null) {
            name = "dead-mans-switch";
            webhook_configs = [
              {
                url_file = credential "dead-mans-switch";
                send_resolved = false;
              }
            ];
          };
        };
      };
    };

    systemd.services.alertmanager.serviceConfig.LoadCredential =
      lib.optional (cfg.slack.webhookFile != null) "slack-webhook:${cfg.slack.webhookFile}"
      ++ lib.optional (
        cfg.deadMansSwitch.urlFile != null
      ) "dead-mans-switch:${cfg.deadMansSwitch.urlFile}";
  };
}
