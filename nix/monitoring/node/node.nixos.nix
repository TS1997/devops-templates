{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  nodeExporterPort = config.services.prometheus.exporters.node.port;
  port = toString nodeExporterPort;

  siteOptions = {
    laravel = "laravelSites";
    wordpress = "wordpressSites";
    symfony = "symfonySites";
    static = "staticSites";
  };

  siteApplications = lib.concatLists (
    lib.mapAttrsToList (
      framework: option:
      lib.mapAttrsToList
        (name: site: {
          inherit name framework;
          inherit (site) domain;
          inherit (site.monitoring) environment;
        })
        (lib.filterAttrs (_: site: site.enable && site.monitoring.enable) config.services.ts1997.${option})
    ) siteOptions
  );

  applications = siteApplications ++ cfg.extraApplications;

  escapeLabel = lib.replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ];

  applicationsMetrics = pkgs.writeText "ts1997-applications.prom" (
    ''
      # HELP ts1997_application_info Applications running on this host.
      # TYPE ts1997_application_info gauge
    ''
    + lib.concatMapStrings (app: ''
      ts1997_application_info{application="${escapeLabel app.name}",framework="${escapeLabel app.framework}",environment="${escapeLabel app.environment}",domain="${escapeLabel app.domain}"} 1
    '') applications
  );
in
{
  options.services.ts1997.monitoring.node = {
    enable = lib.mkEnableOption "Host metrics (node exporter) for the central monitoring server";

    allowFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "203.0.113.10" ];
      description = "IPv4 addresses allowed to scrape the exporters, usually the monitoring server.";
    };

    extraApplications = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Application name, used as `application` label.";
            };
            framework = lib.mkOption {
              type = lib.types.str;
              example = "matomo";
              description = "What the application runs on.";
            };
            environment = lib.mkOption {
              type = lib.types.str;
              default = "production";
              description = "Environment label.";
            };
            domain = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Domain the application is served on.";
            };
          };
        }
      );
      default = [ ];
      description = "Applications that aren't ts1997 sites, added to the application inventory.";
    };

    textfileDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/ts1997-monitoring/textfile";
      readOnly = true;
      description = ''
        Directory read by the node exporter textfile collector. Other modules write
        `<name>.prom` files here (atomically: write a temp file, then rename).
      '';
    };

    export = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      description = "What this host exposes to the monitoring server (exporter ports, applications); read by `lib.monitoring.hostsFrom`.";
    };
  };

  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node.export =
        if cfg.enable then
          {
            exporters.node = nodeExporterPort;
            inherit applications;
          }
        else
          {
            exporters = { };
            applications = [ ];
          };
    }

    (lib.mkIf cfg.enable {
      services.prometheus.exporters.node = {
        enable = true;
        enabledCollectors = [
          "systemd"
          "processes"
          "interrupts"
          "tcpstat"
        ];
        extraFlags = [ "--collector.textfile.directory=${cfg.textfileDirectory}" ];
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.textfileDirectory} 0755 root root -"
        "L+ ${cfg.textfileDirectory}/applications.prom - - - - ${applicationsMetrics}"
      ];

      networking.firewall.extraCommands = lib.concatMapStrings (ip: ''
        iptables -A nixos-fw -p tcp -s ${ip} --dport ${port} -j nixos-fw-accept
      '') cfg.allowFrom;
    })
  ];
}
