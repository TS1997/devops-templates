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

  # Not log sources. /var/lib/mysql stays visible for the slow query log.
  sites = lib.concatMap (option: lib.attrValues (config.services.ts1997.${option} or { })) [
    "laravelSites"
    "wordpressSites"
    "symfonySites"
  ];
  envFiles = map (site: "${site.sharedDir}/.env") (
    lib.filter (site: site.enable && site ? sharedDir) sites
  );
  secretPaths = [
    "/run/agenix"
    "/run/agenix.d"
    "/root"
    "/etc/ssh"
    "/etc/shadow"
    "/var/lib/acme"
    "/var/backup"
    "/var/lib/postgresql"
  ]
  ++ envFiles;

  # laravel-2026-12-12.log: created with content between file syncs, so read from its start.
  datedFiles = glob: "${dirOf glob}/*-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].log";
  hasDatedFiles = path: lib.hasSuffix "/*.log" path;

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

  datedTargets = map (target: target // { __path__ = datedFiles target.__path__; }) (
    lib.filter (target: hasDatedFiles target.__path__) appFileTargets
  );

  # The log files Alloy reads, with their labels for source-specific parsing.
  targets =
    map (
      target:
      target
      // lib.optionalAttrs (hasDatedFiles target.__path__) {
        __path_exclude__ = datedFiles target.__path__;
      }
    ) appFileTargets
    ++ map (file: {
      __path__ = file.path;
      inherit (file) application component;
      log_format = file.format;
      source = "file";
    }) cfg.logs.extraFiles
    ++ lib.optional config.services.nginx.enable {
      __path__ = "/var/log/nginx/access.log";
      component = "nginx";
      source = "access";
    }
    # The default (stderr) goes to the journal instead.
    ++ lib.optional (config.services.nginx.enable && lib.hasPrefix "/" nginxErrorLog) {
      __path__ = nginxErrorLog;
      component = "nginx";
      source = "error";
    }
    ++ lib.optional (config.services.mysql.enable && threshold != null) {
      __path__ = mysqlSlowLog;
      component = "mysql";
      source = "slow";
    };

  domainApps = lib.filter (app: app.domain != "") apps;
  vhostEntries =
    f:
    lib.concatMap (app: [
      (lib.nameValuePair app.domain (f app))
      (lib.nameValuePair "www.${app.domain}" (f app))
    ]) domainApps;

  lookups = {
    inherit (cfg.logs) url fileFormats;
    vhosts = lib.listToAttrs (vhostEntries (app: app.name));
    apdex = lib.listToAttrs (vhostEntries (app: app.apdex.threshold));
    databases = lib.listToAttrs (
      map (app: lib.nameValuePair app.database app.name) (lib.filter (app: app.database != "") apps)
    );
    environments = lib.listToAttrs (map (app: lib.nameValuePair app.name app.environment) apps);
  };

  alloyConfig =
    pkgs.runCommand "ts1997-alloy" { nativeBuildInputs = [ config.services.alloy.package ]; }
      ''
        mkdir -p "$out"
        for source in ${./alloy}/*.alloy; do
          alloy fmt "$source" > "$out/$(basename "$source")"
        done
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
        InaccessiblePaths = map (path: "-${path}") secretPaths;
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
      services.ts1997.monitoring.node.scrapeJobs.alloy = lib.mkIf enabled {
        inherit port;
        metricRelabelConfigs = [
          {
            source_labels = [ "__name__" ];
            regex = "loki_write_.+|loki_process_dropped_lines_total|loki_source_file_.+|loki_source_journal_.+|alloy_build_info|alloy_component_controller_running_components";
            action = "keep";
          }
        ];
      };
    }
  ];
}
