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

  alertRules.groups = [ (import ./rules/node.nix) ];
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
      ruleFiles = [ ((pkgs.formats.yaml { }).generate "node-alerts.yml" alertRules) ];

      alertmanagers = [
        { static_configs = [ { targets = [ "127.0.0.1:${alertmanagerPort}" ]; } ]; }
      ];

      alertmanager = {
        enable = true;
        listenAddress = "127.0.0.1";
        # Single instance; don't open the HA gossip port.
        extraFlags = [ "--cluster.listen-address=" ];
        configuration = {
          route = {
            receiver = "slack";
            group_by = [
              "alertname"
              "instance"
            ];
            repeat_interval = "12h";
          };
          receivers = [
            {
              name = "slack";
              slack_configs = [
                {
                  # Alertmanager runs as a DynamicUser, so the secret comes in via LoadCredential.
                  api_url_file = "/run/credentials/alertmanager.service/slack-webhook";
                  send_resolved = true;
                  title = "[{{ .Status | toUpper }}] {{ .CommonLabels.alertname }} on {{ .CommonLabels.instance }}";
                  text = ''
                    {{ range .Alerts }}{{ .Annotations.summary }}
                    {{ end }}'';
                }
              ];
            }
          ];
        };
      };
    };

    systemd.services.alertmanager.serviceConfig.LoadCredential =
      "slack-webhook:${cfg.slack.webhookFile}";
  };
}
