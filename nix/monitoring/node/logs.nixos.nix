{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.logs.enable;
  port = 12345;
  threshold = cfg.logs.slowQueryThreshold;
  mysqlSlowLog = "${config.services.mysql.dataDir}/slow.log";
  apps = cfg.applications;
  nginxErrorLog = lib.head (lib.splitString " " config.services.nginx.logError);

  # laravel-2026-12-12.log: created with content between file syncs, so read from its start.
  datedFiles = glob: "${dirOf glob}/*-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].log";
  hasDatedFiles = path: lib.hasSuffix "/*.log" path;

  # Determine the log file targets for each application.
  appFileTargets = lib.concatMap (
    app:
    lib.mapAttrsToList (path: component: {
      __path__ = path;
      application = app.name;
      inherit component;
      log_format =
        if component == "laravel" then
          "laravel_auto"
        else if component == "phpfpm" then
          "php"
        else
          "plain";
      source = "file";
    }) app.logFiles
  ) apps;

  # Determine the log file targets for dated files.
  datedTargets = map (target: target // { __path__ = datedFiles target.__path__; }) (
    lib.filter (target: hasDatedFiles target.__path__) appFileTargets
  );

  # The log files Alloy reads, with their labels for source-specific parsing.
  targets =
    # Start with the application file targets.
    map (
      target:
      target
      // lib.optionalAttrs (hasDatedFiles target.__path__) {
        __path_exclude__ = datedFiles target.__path__;
      }
    ) appFileTargets
    # Include the extra files specified in the configuration.
    ++ map (file: {
      __path__ = file.path;
      inherit (file) application component;
      log_format = file.format;
      source = "file";
    }) cfg.logs.extraFiles
    # Include the nginx access log if enabled.
    ++ lib.optional config.services.nginx.enable {
      __path__ = "/var/log/nginx/access.log";
      component = "nginx";
      source = "access";
    }
    # Include the nginx error log if enabled; the default (stderr) goes to the journal instead.
    ++ lib.optional (config.services.nginx.enable && lib.hasPrefix "/" nginxErrorLog) {
      __path__ = nginxErrorLog;
      component = "nginx";
      source = "error";
    }
    # Include the MySQL slow query log if enabled and the threshold is set.
    ++ lib.optional (config.services.mysql.enable && threshold != null) {
      __path__ = mysqlSlowLog;
      component = "mysql";
      source = "slow";
    };

  # Applications by host name, with and without www.
  appsByHost = lib.listToAttrs (
    lib.concatMap (app: [
      (lib.nameValuePair app.domain app)
      (lib.nameValuePair "www.${app.domain}" app)
    ]) (lib.filter (app: app.domain != "") apps)
  );

  # Lookups for Alloy, including vhosts, apdex thresholds, databases, and environments.
  lookups = {
    inherit (cfg.logs) url fileFormats;
    vhosts = lib.mapAttrs (_: app: app.name) appsByHost;
    apdex = lib.mapAttrs (_: app: app.apdex.threshold) appsByHost;
    databases = lib.listToAttrs (
      map (app: lib.nameValuePair app.database app.name) (lib.filter (app: app.database != "") apps)
    );
    environments = lib.listToAttrs (map (app: lib.nameValuePair app.name app.environment) apps);
  };

  faro = import ./faro/faro-config.nixos.nix {
    inherit lib pkgs;
    applications = apps;
  };

  alloyConfig =
    pkgs.runCommand "ts1997-alloy" { nativeBuildInputs = [ config.services.alloy.package ]; }
      ''
        mkdir -p "$out"
        for source in ${./alloy}/*.alloy; do
          alloy fmt "$source" > "$out/$(basename "$source")"
        done
        alloy fmt ${faro.receivers} > "$out/faro-receivers.alloy"
        alloy validate "$out"
      '';
in
{
  config = lib.mkMerge [
    (lib.mkIf enabled {
      services.alloy = {
        enable = true;
        extraFlags = [
          "--server.http.listen-addr=0.0.0.0:${toString port}"
          "--disable-reporting"
        ];
      };

      # Alloy re-reads the JSON files when they change.
      environment.etc = {
        "alloy/ts1997-journal.alloy".source = "${alloyConfig}/journal.alloy";
        "alloy/ts1997-files.alloy".source = "${alloyConfig}/files.alloy";
        "alloy/ts1997-dated.alloy".source = "${alloyConfig}/dated.alloy";
        "alloy/ts1997-pipeline.alloy".source = "${alloyConfig}/pipeline.alloy";
        "alloy/ts1997-faro.alloy".source = "${alloyConfig}/faro.alloy";
        "alloy/ts1997-faro-receivers.alloy".source = "${alloyConfig}/faro-receivers.alloy";
        "alloy/ts1997-targets.json".text = builtins.toJSON targets;
        "alloy/ts1997-dated-targets.json".text = builtins.toJSON datedTargets;
        "alloy/ts1997-lookups.json".text = builtins.toJSON lookups;
      };

      systemd.services.alloy.serviceConfig = {
        LoadCredential = [ "loki-password:${cfg.logs.passwordFile}" ];
        # Application, nginx, PHP-FPM and MySQL logs belong to different users.
        AmbientCapabilities = [ "CAP_DAC_READ_SEARCH" ];
        CapabilityBoundingSet = [ "CAP_DAC_READ_SEARCH" ];
        # The capability reads everything else too; hide what holds secrets.
        InaccessiblePaths = map (path: "-${path}") cfg.logs.hiddenPaths;
      };

      services.mysql.settings.mysqld = lib.mkIf (threshold != null) {
        slow_query_log = lib.mkDefault 1;
        long_query_time = lib.mkDefault threshold;
        slow_query_log_file = lib.mkDefault mysqlSlowLog;
      };

      services.logrotate.settings.mysql-slow-log =
        lib.mkIf (config.services.mysql.enable && threshold != null)
          {
            files = mysqlSlowLog;
            frequency = "weekly";
            rotate = 4;
            copytruncate = true;
            missingok = true;
            compress = true;
          };

      services.postgresql.settings = lib.mkIf (threshold != null) {
        log_min_duration_statement = lib.mkDefault (builtins.floor (threshold * 1000));
        # The database name maps slow statements to the application.
        log_line_prefix = lib.mkDefault "[%p] db=%d ";
      };
    })

    {
      # /var/lib/mysql stays visible for the slow query log.
      services.ts1997.monitoring.node.logs.hiddenPaths = [
        "/run/agenix"
        "/run/agenix.d"
        "/root"
        "/etc/ssh"
        "/etc/shadow"
        "/var/lib/acme"
        "/var/backup"
        "/var/lib/postgresql"
      ]
      ++ lib.concatMap (sites: lib.mapAttrsToList (_: site: "${site.sharedDir}/.env") sites) (
        lib.attrValues config.services.ts1997.sites
      );

      services.ts1997.monitoring.node.scrapeJobs.alloy = lib.mkIf enabled {
        inherit port;
        metricRelabelConfigs = [
          {
            source_labels = [ "__name__" ];
            regex = "loki_write_.+|loki_process_dropped_lines_total|loki_source_file_.+|loki_source_journal_.+|alloy_build_info|alloy_component_controller_running_components|ts1997_log_errors_total|faro_receiver_(exceptions|logs|events|exporter_errors)_total";
            action = "keep";
          }
        ];
      };
    }
  ];
}
