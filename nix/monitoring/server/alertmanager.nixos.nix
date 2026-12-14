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

  # Alertmanager runs as a DynamicUser, so secrets come in via LoadCredential.
  credential = name: "/run/credentials/alertmanager.service/${name}";

  slackFile = cfg.receivers.slack.webhookFile;
  discordFile = cfg.receivers.discord.webhookFile;
  hasReceiver = slackFile != null || discordFile != null;

  templates = pkgs.replaceVars ./templates/notifications.tmpl { inherit (server) domain; };
  title = ''{{ template "ts1997.title" . }}'';
  text = ''{{ template "ts1997.text" . }}'';

  # Exporters scraped from the hosts, not the central services on this one.
  nodeLocalJobs = lib.remove "node" (
    lib.unique (lib.concatMap (host: lib.attrNames host.exporters) (lib.attrValues server.hosts))
  );
in
{
  options.services.ts1997.monitoring.alerting = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/alerting-options.nixos.nix ];
    };
    default = { };
    description = "Alert rules and Alertmanager notifications of the monitoring server.";
  };

  config = lib.mkIf server.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.requireDelivery -> cfg.enable && hasReceiver;
            message = "services.ts1997.monitoring.alerting.requireDelivery needs alerting enabled and receivers.slack or receivers.discord.";
          }
        ];
      }

      (lib.mkIf cfg.enable {
        assertions = lib.concatLists (
          lib.mapAttrsToList (
            name: intervals:
            map (interval: {
              assertion = interval ? location;
              message = "services.ts1997.monitoring.alerting.muteTimeIntervals.${name} needs an explicit `location` (time zone) on every interval.";
            }) intervals
          ) cfg.muteTimeIntervals
        );

        warnings = lib.optional (
          !cfg.requireDelivery && !hasReceiver
        ) "services.ts1997.monitoring.alerting has no human receiver; alerts are not delivered to anyone.";

        services.prometheus = {
          alertmanagers = [
            { static_configs = [ { targets = [ "127.0.0.1:${alertmanagerPort}" ]; } ]; }
          ];

          alertmanager = {
            enable = true;
            listenAddress = "127.0.0.1";
            # Single instance; don't open the HA gossip port.
            extraFlags = [ "--cluster.listen-address=" ];
            configuration = {
              templates = [ templates ];
              route = {
                receiver = "default";
                group_by = cfg.grouping.groupBy;
                group_wait = cfg.grouping.groupWait;
                group_interval = cfg.grouping.groupInterval;
                # Alerts with an unexpected severity still reach a human.
                repeat_interval = "4h";
                routes = [
                  # Dashboard only.
                  {
                    matchers = [ ''severity="info"'' ];
                    receiver = "none";
                  }
                  (
                    {
                      matchers = [ ''severity="warning"'' ];
                      receiver = "default";
                      repeat_interval = "24h";
                    }
                    // lib.optionalAttrs (cfg.muteTimeIntervals != { }) {
                      mute_time_intervals = lib.attrNames cfg.muteTimeIntervals;
                    }
                  )
                  {
                    matchers = [ ''severity="critical"'' ];
                    receiver = "default";
                    repeat_interval = "4h";
                  }
                ];
              };

              inhibit_rules =
                # A failed node scrape makes that host's other exporter alerts redundant.
                lib.optional (nodeLocalJobs != [ ]) {
                  source_matchers = [
                    ''alertname="InstanceDown"''
                    ''server=~".+"''
                  ];
                  target_matchers = [
                    ''alertname="ExporterDown"''
                    ''job=~"${lib.concatMapStringsSep "|" lib.escapeRegex nodeLocalJobs}"''
                  ];
                  equal = [ "server" ];
                };

              receivers = [
                { name = "none"; }
                (
                  {
                    name = "default";
                  }
                  // lib.optionalAttrs (slackFile != null) {
                    slack_configs = [
                      {
                        api_url_file = credential "slack-webhook";
                        send_resolved = true;
                        inherit title text;
                        title_link = ''{{ template "ts1997.link" .CommonLabels }}'';
                      }
                    ];
                  }
                  // lib.optionalAttrs (discordFile != null) {
                    discord_configs = [
                      {
                        webhook_url_file = credential "discord-webhook";
                        send_resolved = true;
                        inherit title;
                        message = text;
                      }
                    ];
                  }
                )
              ];
            }
            // lib.optionalAttrs (cfg.muteTimeIntervals != { }) {
              time_intervals = lib.mapAttrsToList (name: intervals: {
                inherit name;
                time_intervals = intervals;
              }) cfg.muteTimeIntervals;
            };
          };
        };

        systemd.services.alertmanager.serviceConfig.LoadCredential =
          lib.optional (slackFile != null) "slack-webhook:${slackFile}"
          ++ lib.optional (discordFile != null) "discord-webhook:${discordFile}";
      })
    ]
  );
}
