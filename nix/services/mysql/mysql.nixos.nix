{
  config,
  lib,
  util,
  ...
}:
let
  cfg = config.services.ts1997.mysql;
in
{
  options.services.ts1997.mysql = lib.mkOption {
    type = util.submodule {
      imports = [
        ./options/mysql-options.base.nix
        ./options/mysql-options.nixos.nix
      ];
    };
    default = { };
    description = "MySQL service configuration.";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.dumpScript ];

    services.mysql = {
      enable = cfg.enable;
      package = cfg.package;

      # MySQL 8 keeps binlogs 30 days by default and fills the disk; nothing replicates.
      settings.mysqld.binlog_expire_logs_seconds = lib.mkDefault 86400;

      initialDatabases = map (dbCfg: {
        name = dbCfg.name;
      }) cfg.databases;

      ensureDatabases = map (dbCfg: dbCfg.name) cfg.databases;

      ensureUsers = map (dbCfg: {
        name = dbCfg.user;
        ensurePermissions = {
          "${dbCfg.name}.*" = "ALL PRIVILEGES";
        };
      }) cfg.databases;
    };
  };
}
