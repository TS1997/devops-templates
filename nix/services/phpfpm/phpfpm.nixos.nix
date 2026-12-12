{
  config,
  lib,
  util,
  ...
}:
let
  cfg = config.services.ts1997.phpfpm;
in
{
  options.services.ts1997.phpfpm = lib.mkOption {
    type = util.submodule {
      imports = [
        ./options/phpfpm-options.base.nix
        ./options/phpfpm-options.nixos.nix
      ];
    };
    default = { };
    description = "PHP-FPM configuration.";
  };

  config = lib.mkIf (cfg.enable) {
    users.users = lib.mkMerge (
      lib.mapAttrsToList (_: poolCfg: {
        ${poolCfg.user}.packages = [ poolCfg.fullPackage ];
      }) cfg.pools
    );

    systemd.tmpfiles.rules = [
      "d /var/log/php-fpm 0755 root root -"
    ]
    ++ lib.mapAttrsToList (
      poolName: poolCfg: "f /var/log/php-fpm/${poolName}-error.log 0640 ${poolCfg.user} - -"
    ) cfg.pools;

    # PHP reopens error_log for every message, so moving the file aside needs no signal.
    services.logrotate.settings = lib.mapAttrs' (
      poolName: poolCfg:
      lib.nameValuePair "php-fpm-${poolName}" {
        files = "/var/log/php-fpm/${poolName}-error.log";
        frequency = "daily";
        maxsize = "50M";
        rotate = 14;
        compress = true;
        delaycompress = true;
        missingok = true;
        notifempty = true;
        create = "0640 ${poolCfg.user} root";
      }
    ) cfg.pools;

    services.phpfpm = {
      phpPackage = cfg.fullPackage;
      extraConfig = cfg.extraConfig;

      pools = lib.mapAttrs (poolName: poolCfg: {
        extraConfig = poolCfg.extraConfig;
        phpEnv = poolCfg.phpEnv;
        phpOptions = poolCfg.phpOptions + ''
          error_log = /var/log/php-fpm/${poolName}-error.log
        '';
        phpPackage = poolCfg.fullPackage;
        # Errors go to the log, never into responses; admin values can't be changed with ini_set().
        settings =
          removeAttrs poolCfg.settings [
            "php_flag[display_errors]"
            "php_value[display_errors]"
          ]
          // {
            "listen.owner" = "nginx";
            "listen.group" = poolCfg.user;
            "listen.mode" = "0660";
            "php_admin_value[error_log]" = "/var/log/php-fpm/${poolName}-error.log";
            "php_admin_flag[display_errors]" = false;
            "php_admin_flag[display_startup_errors]" = false;
            "php_admin_flag[log_errors]" = true;
          };
        user = poolCfg.user;
      }) cfg.pools;
    };
  };
}
