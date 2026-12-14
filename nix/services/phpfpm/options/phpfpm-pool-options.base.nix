{ config, lib, ... }:
{
  imports = [ ./phpfpm-package-options.base.nix ];

  options = {
    extraConfig = lib.mkOption {
      type = lib.types.nullOr lib.types.lines;
      default = null;
      description = "Global PHP-FPM configuration.";
    };

    phpEnv = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Environment variables for the PHP-FPM pool.";
    };

    maxExecutionTime = lib.mkOption {
      type = lib.types.int;
      default = 300;
      description = "The maximum execution time for PHP scripts in seconds.";
    };

    memoryLimit = lib.mkOption {
      type = lib.types.str;
      default = "512M";
      description = "PHP memory_limit for the PHP-FPM pool.";
    };

    phpOptions = lib.mkOption {
      type =
        with lib.types;
        attrsOf (
          nullOr (oneOf [
            bool
            int
            float
            str
          ])
        );
      default = { };
      description = "php.ini options for the PHP-FPM pool (overridden by the package `ini`).";
    };

    settings = lib.mkOption {
      type =
        with lib.types;
        attrsOf (oneOf [
          str
          int
          bool
        ]);
      default = { };
      description = "Additional PHP-FPM pool settings.";
    };
  };

  # Per-key defaults so individual values can be overridden without dropping the rest.
  config.phpOptions = lib.mapAttrs (_: lib.mkDefault) {
    error_reporting = -1;
    log_errors = true;
    log_errors_max_len = 0;
    upload_max_filesize = "64M";
    post_max_size = "64M";
    memory_limit = config.memoryLimit;
    max_execution_time = config.maxExecutionTime;
  };

  # php.ini values belong in phpOptions; php_value here would override the package `ini`.
  config.settings = lib.mapAttrs (_: lib.mkDefault) {
    "clear_env" = "no";
    "pm" = "dynamic";
    "pm.max_children" = 10;
    "pm.start_servers" = 10;
    "pm.min_spare_servers" = 1;
    "pm.max_spare_servers" = 10;
    "request_terminate_timeout" = config.maxExecutionTime + 60;
    "php_flag[display_errors]" = true;
    "php_admin_flag[log_errors]" = true;
    "catch_workers_output" = true;
  };
}
