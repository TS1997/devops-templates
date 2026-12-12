{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  sites = config.services.ts1997.laravelSites;
  schedulerSites = lib.filterAttrs (name: siteCfg: siteCfg.scheduler.enable) sites;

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
    with pkgs;
    [
      gzip
      gnutar
      siteCfg.phpPool.fullPackage
    ]
    ++ dbPackage siteCfg
    ++ siteCfg.scheduler.packages;
in
{
  config = lib.mkIf (schedulerSites != { }) {
    systemd.services = lib.mapAttrs' (
      name: siteCfg:
      lib.nameValuePair "laravel-scheduler-${name}" {
        description = "Laravel Scheduler for ${siteCfg.appName}";
        after = [ "network.target" ] ++ import ./site-dependencies.nix { inherit lib name siteCfg; };
        wants = import ./site-dependencies.nix { inherit lib name siteCfg; };
        wantedBy = [ "multi-user.target" ];

        path = mkPackages siteCfg;

        unitConfig.ConditionPathExists = "${siteCfg.currentDir}/artisan";

        serviceConfig = {
          Type = "oneshot";
          Slice = util.appSlice name;
          User = siteCfg.user;
          WorkingDirectory = siteCfg.currentDir;
          ExecStart = "${siteCfg.phpPool.fullPackage}/bin/php artisan schedule:run${lib.optionalString siteCfg.scheduler.quietWhenIdle " --whisper"}";
        };
      }
    ) schedulerSites;

    systemd.timers = lib.mapAttrs' (
      name: siteCfg:
      lib.nameValuePair "laravel-scheduler-${name}" {
        description = "Timer for ${siteCfg.appName} Scheduler";
        wantedBy = [ "timers.target" ];

        timerConfig = {
          OnCalendar = "*:0/1"; # every minute
          Persistent = true;
          Unit = "laravel-scheduler-${name}.service";
        };
      }
    ) schedulerSites;
  };
}
