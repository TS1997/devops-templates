{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;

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
  }) cfg.extraApplications;
in
{
  # Sorted so generated files don't change when module import order does.
  services.ts1997.monitoring.node.applications = lib.sort (a: b: a.name < b.name) (
    siteApplications ++ extraApplications
  );
}
