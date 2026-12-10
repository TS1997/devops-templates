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

  siteOptions = {
    laravel = "laravelSites";
    wordpress = "wordpressSites";
    symfony = "symfonySites";
    static = "staticSites";
  };

  siteHost =
    site:
    if (site.forceWWW or false) && !(lib.hasPrefix "www." site.domain) then
      "www.${site.domain}"
    else
      site.domain;

  # Sites behind nginx basic auth are up when they answer 401.
  hasBasicAuth =
    name:
    let
      vhost = config.services.nginx.virtualHosts.${name} or null;
    in
    vhost != null && (vhost.basicAuth != { } || vhost.basicAuthFile != null);

  probe = host: http: basicAuth: {
    url = lib.optionalString (host != "" && http.enable) "https://${host}${http.path}";
    validStatusCodes =
      if http.validStatusCodes != [ ] then http.validStatusCodes else lib.optional basicAuth 401;
  };

  siteApplications = lib.concatLists (
    lib.mapAttrsToList (
      framework: option:
      lib.mapAttrsToList
        (name: site: {
          inherit name framework;
          inherit (site) domain;
          inherit (site.monitoring) environment;
          database = if site.database.enable or false then site.database.name else "";
          probe = probe (siteHost site) site.monitoring.http (hasBasicAuth name);
          directory = site.workingDir;
        })
        (lib.filterAttrs (_: site: site.enable && site.monitoring.enable) config.services.ts1997.${option})
    ) siteOptions
  );

  extraApplications = map (app: {
    inherit (app)
      name
      framework
      environment
      domain
      database
      ;
    probe = probe app.domain app.http false;
    directory = null;
  }) cfg.extraApplications;

  # Sorted so the generated file doesn't change when module import order does.
  applications = lib.sort (a: b: a.name < b.name) (siteApplications ++ extraApplications);

  escapeLabel = lib.replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ];

  applicationsMetrics = pkgs.writeText "ts1997-applications.prom" (
    ''
      # HELP ts1997_application_info Applications running on this host.
      # TYPE ts1997_application_info gauge
    ''
    + lib.concatMapStrings (app: ''
      ts1997_application_info{application="${escapeLabel app.name}",framework="${escapeLabel app.framework}",environment="${escapeLabel app.environment}",domain="${escapeLabel app.domain}",database="${escapeLabel app.database}"} 1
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
    ./exporters/backups.nixos.nix
    ./exporters/disk-usage.nixos.nix
  ];

  options.services.ts1997.monitoring.node = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/node-options.nixos.nix ];
    };
    default = { };
    description = "Node exporter and application inventory for the central monitoring server.";
  };

  # Definitions of the `node` option itself can't be wrapped in a `mkIf` that reads it,
  # so conditions go inside the submodule.
  config = lib.mkMerge [
    {
      services.ts1997.monitoring.node = {
        inherit applications;
        scrapeJobs = lib.mkIf cfg.enable { node.port = nodeExporterPort; };

        export =
          if cfg.enable then
            {
              exporters = lib.mapAttrs (_: job: removeAttrs job [ "_module" ]) cfg.scrapeJobs;
              applications = map (app: removeAttrs app [ "directory" ]) cfg.applications;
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

      networking.firewall.extraCommands = lib.concatMapStrings (
        port:
        lib.concatMapStrings (ip: ''
          iptables -A nixos-fw -p tcp -s ${ip} --dport ${toString port} -j nixos-fw-accept
        '') cfg.allowFrom
      ) ports;
    })
  ];
}
