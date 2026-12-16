{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  sites = config.services.ts1997.laravelSites;
  ssrSites = lib.filterAttrs (_: siteCfg: siteCfg.inertiaSsr.enable) sites;

  dbPackage =
    siteCfg:
    if siteCfg.database.enable then
      (
        if siteCfg.database.driver == "pgsql" then
          [ config.services.ts1997.pgsql.package ]
        else
          [ config.services.ts1997.mysql.package ]
      )
    else
      [ ];

  mkPackages =
    siteCfg:
    [
      (if siteCfg.inertiaSsr.nodejs != null then siteCfg.inertiaSsr.nodejs else pkgs.nodejs_24)
      siteCfg.phpPool.fullPackage
    ]
    ++ dbPackage siteCfg
    ++ siteCfg.inertiaSsr.packages;

  # The SSR server always listens on Inertia's default port, inside its own network namespace.
  ssrPort = 13714;

  listenAddress = siteCfg: "${siteCfg.inertiaSsr.host}:${toString siteCfg.inertiaSsr.port}";
  startCommand =
    siteCfg:
    lib.optionalString siteCfg.inertiaSsr.frameJournalErrors ''
      export NODE_OPTIONS="--require=${../scripts/inertia-ssr-log.cjs} ''${NODE_OPTIONS:-}"
    ''
    + siteCfg.inertiaSsr.command;
  duplicateAddresses = lib.filterAttrs (_: names: lib.length names > 1) (
    lib.groupBy' (names: name: names ++ [ name ]) [ ] (name: listenAddress ssrSites.${name}) (
      lib.attrNames ssrSites
    )
  );
in
{
  config = lib.mkIf (ssrSites != { }) {
    assertions = lib.mapAttrsToList (address: names: {
      assertion = false;
      message = "Laravel sites ${lib.concatStringsSep ", " names} use the same Inertia SSR address ${address}; set inertiaSsr.port on one of them.";
    }) duplicateAddresses;

    systemd.sockets = lib.mapAttrs' (
      name: siteCfg:
      lib.nameValuePair "laravel-inertia-ssr-proxy-${name}" {
        description = "Inertia SSR socket for ${siteCfg.appName}";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ (listenAddress siteCfg) ];
      }
    ) ssrSites;

    systemd.services =
      lib.mapAttrs' (
        name: siteCfg:
        lib.nameValuePair "laravel-inertia-ssr-proxy-${name}" {
          description = "Inertia SSR proxy for ${siteCfg.appName}";
          wants = [ "laravel-inertia-ssr-${name}.service" ];
          after = [ "laravel-inertia-ssr-${name}.service" ];
          unitConfig.JoinsNamespaceOf = "laravel-inertia-ssr-${name}.service";

          serviceConfig = {
            Slice = util.appSlice name;
            User = siteCfg.user;
            Group = siteCfg.user;
            PrivateNetwork = true;
            ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString ssrPort}";
          };
        }
      ) ssrSites
      // lib.mapAttrs' (
        name: siteCfg:
        lib.nameValuePair "laravel-inertia-ssr-${name}" {
          description = "Laravel Inertia SSR server for ${siteCfg.appName}";
          after = [ "network.target" ] ++ import ./site-dependencies.nix { inherit lib name siteCfg; };
          wants = import ./site-dependencies.nix { inherit lib name siteCfg; };
          wantedBy = [ "multi-user.target" ];

          path = mkPackages siteCfg;
          script = startCommand siteCfg;

          # Bundle paths inertia-laravel's BundleDetector looks for (v3 builds app.js from app.tsx).
          unitConfig.ConditionPathExists = [
            "${siteCfg.currentDir}/artisan"
            "|${siteCfg.currentDir}/bootstrap/ssr/ssr.mjs"
            "|${siteCfg.currentDir}/bootstrap/ssr/ssr.js"
            "|${siteCfg.currentDir}/bootstrap/ssr/app.mjs"
            "|${siteCfg.currentDir}/bootstrap/ssr/app.js"
          ];

          serviceConfig = {
            Type = "simple";
            Slice = util.appSlice name;
            User = siteCfg.user;
            Group = siteCfg.user;
            WorkingDirectory = siteCfg.currentDir;
            Restart = "always";
            RestartSec = 10;
            PrivateNetwork = true;
          };
        }
      ) ssrSites;
  };
}
