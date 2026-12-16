{
  config,
  lib,
  util,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  ts1997 = config.services.ts1997;

  probe = baseUrl: http: {
    url = lib.optionalString (baseUrl != "" && http.enable) "${baseUrl}${http.path}";
    inherit (http) validStatusCodes;
  };

  # The application's own services run in its slice (util.appSlice); shared services are matched
  # by domain (nginx) or database name.
  vhosts = config.services.nginx.virtualHosts;
  servedDomains = lib.concatLists (
    lib.mapAttrsToList (
      name: vhost:
      [ (if vhost.serverName != null then vhost.serverName else name) ] ++ vhost.serverAliases
    ) vhosts
  );
  databaseNames = service: lib.optionals service.enable (map (db: db.name) service.databases);

  # PHP errors (and WordPress' debug.log) go to the pool's error log (services/phpfpm).
  phpErrorLog =
    name:
    lib.optionalAttrs (ts1997.phpfpm.enable && ts1997.phpfpm.pools ? ${name}) {
      ${ts1997.phpfpm.pools.${name}.errorLog} = "phpfpm";
    };

  frameworkLogs = {
    laravel = site: { "${site.sharedDir}/storage/logs/*.log" = "laravel"; };
  };

  # Group systemd units by their slice.
  unitsBySlice = lib.groupBy (unit: unit.slice) (
    lib.filter (unit: lib.isString unit.slice) (
      lib.mapAttrsToList (name: service: {
        inherit name;
        slice = service.serviceConfig.Slice or null;
      }) config.systemd.services
    )
  );

  # phpfpm-<app> -> phpfpm, laravel-queue-worker-<app>-3 -> laravel-queue-worker
  unitComponent =
    name: unit:
    let
      match = builtins.match "(.+)-${lib.escapeRegex name}(-[0-9]+)?" unit;
    in
    if match == null then unit else lib.head match;

  # Determine the component name for a given unit based on its name and the application name.
  ownUnits =
    name:
    lib.listToAttrs (
      map (unit: lib.nameValuePair "${unit.name}.service" (unitComponent name unit.name)) (
        unitsBySlice.${util.appSlice name} or [ ]
      )
    );

  # Determine the components for each site based on its own units and shared services.
  detectComponents =
    {
      name,
      domain,
      database,
    }:
    let
      shared = {
        nginx = vhosts ? ${name} || (domain != "" && lib.elem domain servedDomains);
        mysql = database != "" && lib.elem database (databaseNames ts1997.mysql);
        postgres = database != "" && lib.elem database (databaseNames ts1997.pgsql);
      };
      own = lib.attrValues (ownUnits name);
    in
    lib.sort (a: b: a < b) (
      lib.unique (lib.attrNames (lib.filterAttrs (_: present: present) shared) ++ own)
    );

  # Determine the applications for each site based on the site options and the framework.
  siteApplications = lib.concatLists (
    lib.mapAttrsToList (
      framework: sites:
      lib.mapAttrsToList (
        name: site:
        let
          database = if site.database.enable or false then site.database.name else "";
        in
        {
          inherit name framework database;
          inherit (site) domain;
          inherit (site.monitoring) environment;
          components = detectComponents {
            inherit name database;
            inherit (site) domain;
          };
          units = ownUnits name;
          probe = probe site.appUrl site.monitoring.http;
          apdex = { inherit (site.monitoring.apdex) threshold; };
          directory = site.workingDir;
          logFiles = phpErrorLog name // (frameworkLogs.${framework} or (_: { })) site;
          frontend = {
            inherit (site.monitoring.frontend) enable;
            sourcemaps = lib.concatMap (
              url:
              lib.mapAttrsToList (urlPath: path: {
                inherit path;
                urlPrefix = "${url}${urlPath}";
              }) site.monitoring.frontend.sourcemaps
            ) ([ site.appUrl ] ++ site.extraAppUrls or [ ]);
          };
        }
      ) (lib.filterAttrs (_: site: site.monitoring.enable) sites)
    ) ts1997.sites
  );

  # Determine the extra applications based on the extraApplications option.
  extraApplications = map (
    app:
    let
      # A database named after the application counts as its database.
      database =
        if app.database != "" then
          app.database
        else
          lib.optionalString (lib.elem app.name (
            databaseNames ts1997.mysql ++ databaseNames ts1997.pgsql
          )) app.name;
    in
    {
      inherit (app)
        name
        framework
        environment
        domain
        ;
      inherit database;
      components = detectComponents {
        inherit (app) name domain;
        inherit database;
      };
      units = ownUnits app.name;
      probe = probe (lib.optionalString (app.domain != "") "https://${app.domain}") app.http;
      apdex = { inherit (app.apdex) threshold; };
      logFiles = phpErrorLog app.name;
    }
  ) cfg.extraApplications;
in
{
  # Sorted so generated files don't change when module import order does.
  services.ts1997.monitoring.node.applications = lib.sort (a: b: a.name < b.name) (
    siteApplications ++ extraApplications
  );
}
