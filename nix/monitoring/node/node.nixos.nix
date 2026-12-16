{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  nodeExporterPort = config.services.prometheus.exporters.node.port;

  escapeLabel = lib.replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ];

  # Histogram `le` values as Prometheus stores them (4 -> "4.0", 0.5 -> "0.5").
  leLabel = seconds: builtins.toJSON (seconds * 1.0);

  # One loop per metric: the text format needs all samples of a metric together, under one HELP/TYPE.
  applicationsMetrics = pkgs.writeText "ts1997-applications.prom" (
    ''
      # HELP ts1997_application_info Applications running on this host.
      # TYPE ts1997_application_info gauge
    ''
    + lib.concatMapStrings (app: ''
      ts1997_application_info{application="${escapeLabel app.name}",framework="${escapeLabel app.framework}",environment="${escapeLabel app.environment}",domain="${escapeLabel app.domain}",database="${escapeLabel app.database}"} 1
    '') cfg.applications
    + ''
      # HELP ts1997_application_component_info Components (services) each application uses.
      # TYPE ts1997_application_component_info gauge
    ''
    + lib.concatMapStrings (
      app:
      lib.concatMapStrings (component: ''
        ts1997_application_component_info{application="${escapeLabel app.name}",component="${component}"} 1
      '') app.components
    ) cfg.applications
    + ''
      # HELP ts1997_application_unit_info systemd services in each application's slice; `name` as in node_systemd_*.
      # TYPE ts1997_application_unit_info gauge
    ''
    + lib.concatMapStrings (
      app:
      lib.concatStrings (
        lib.mapAttrsToList (unit: component: ''
          ts1997_application_unit_info{application="${escapeLabel app.name}",component="${component}",name="${unit}"} 1
        '') app.units
      )
    ) cfg.applications
    + ''
      # HELP ts1997_application_apdex_info Apdex target and tolerated limit per application, as histogram `le` values.
      # TYPE ts1997_application_apdex_info gauge
    ''
    + lib.concatMapStrings (app: ''
      ts1997_application_apdex_info{application="${escapeLabel app.name}",satisfied="${leLabel app.apdex.threshold}",tolerated="${
        leLabel (4 * app.apdex.threshold)
      }"} 1
    '') cfg.applications
  );

  ports = lib.unique (lib.mapAttrsToList (_: job: job.port) cfg.scrapeJobs);
in
{
  imports = [
    ./exporters/nginx.nixos.nix
    ./exporters/phpfpm.nixos.nix
    ./exporters/mysqld.nixos.nix
    ./exporters/postgres.nixos.nix
    ./exporters/redis.nixos.nix
    ./exporters/cadvisor.nixos.nix
    ./collectors/backups.nixos.nix
    ./collectors/certificates.nixos.nix
    ./collectors/disk-usage.nixos.nix
    ./collectors/fail2ban.nixos.nix
    ./collectors/laravel-queues.nixos.nix
    ./logs.nixos.nix
    ./faro/faro.nixos.nix
  ];

  options.services.ts1997.monitoring.node = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/node-options.nixos.nix ];
      config._module.args.nixosConfig = config;
    };
    default = { };
    description = "Node exporter and application inventory for the central monitoring server.";
  };

  # Definitions of the `node` option itself can't be wrapped in a `mkIf` that reads it,
  # so conditions go inside the submodule.
  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node = {
        scrapeJobs = lib.mkIf cfg.enable { node.port = nodeExporterPort; };

        export =
          if cfg.enable then
            {
              exporters = cfg.scrapeJobs;
              applications = map (
                app:
                removeAttrs app [
                  "directory"
                  "logFiles"
                  "frontend"
                ]
              ) cfg.applications;
            }
          else
            {
              exporters = { };
              applications = [ ];
            };
      };
    }

    (lib.mkIf cfg.enable {
      # The exporters listen on all interfaces; only these iptables rules keep them private.
      assertions = [
        {
          assertion = config.networking.firewall.enable && !config.networking.nftables.enable;
          message = "services.ts1997.monitoring.node restricts the exporter ports with iptables rules, so it needs networking.firewall.enable without networking.nftables.enable.";
        }
      ];

      # Probes from the monitoring server get past basic auth and see the real status code.
      services.ts1997.nginx.basicAuthBypass = cfg.probeFrom;

      services.prometheus.exporters.node = {
        enable = true;
        enabledCollectors = [
          "systemd"
          "processes"
          "interrupts"
          "tcpstat"
        ];
        extraFlags = [
          "--collector.textfile.directory=${cfg.textfileDirectory}"
          "--collector.systemd.enable-restarts-metrics"
          "--collector.systemd.enable-start-time-metrics"
        ];
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.textfileDirectory} 0755 root root -"
        "L+ ${cfg.textfileDirectory}/applications.prom - - - - ${applicationsMetrics}"
      ];

      # Firewall rules to allow access to the exporter ports from allowed IPs.
      networking.firewall.extraCommands = lib.concatMapStrings (
        port:
        lib.concatMapStrings (ip: ''
          ${
            if lib.hasInfix ":" ip then "ip6tables" else "iptables"
          } -A nixos-fw -p tcp -s ${ip} --dport ${toString port} -j nixos-fw-accept
        '') cfg.allowFrom
      ) ports;
    })
  ];
}
