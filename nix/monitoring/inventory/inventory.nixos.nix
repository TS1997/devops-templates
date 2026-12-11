{
  config,
  lib,
  util,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  ts1997 = config.services.ts1997;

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
      own = map (unit: unitComponent name unit.name) (unitsBySlice.${util.appSlice name} or [ ]);
    in
    lib.sort (a: b: a < b) (
      lib.unique (lib.attrNames (lib.filterAttrs (_: present: present) shared) ++ own)
    );

  siteApplications = lib.concatLists (
    lib.mapAttrsToList (
      framework: option:
      lib.mapAttrsToList
        (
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
            probe = probe (siteHost site) site.monitoring.http (hasBasicAuth name);
            directory = site.workingDir;
          }
        )
        (lib.filterAttrs (_: site: site.enable && site.monitoring.enable) config.services.ts1997.${option})
    ) siteOptions
  );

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
      probe = probe app.domain app.http false;
    }
  ) cfg.extraApplications;
in
{
  # Sorted so generated files don't change when module import order does.
  services.ts1997.monitoring.node.applications = lib.sort (a: b: a.name < b.name) (
    siteApplications ++ extraApplications
  );
}
