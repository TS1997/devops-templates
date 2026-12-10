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

  # Sorted so the generated file doesn't change when module import order does.
  applications = lib.sort (a: b: a.name < b.name) (siteApplications ++ cfg.extraApplications);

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
  options.services.ts1997.monitoring.node = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/node-options.nixos.nix ];
    };
    default = { };
    description = "Node exporter and application inventory for the central monitoring server.";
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
