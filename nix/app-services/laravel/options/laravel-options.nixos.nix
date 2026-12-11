{
  config,
  lib,
  name,
  pkgs,
  ...
}:
{
  options = {
    scheduler.packages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Additional packages to include in the Laravel Scheduler service environment.";
    };

    queue = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        options = {
          packages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [ ];
            description = "Additional packages to include in the Laravel Queue Worker service environment.";
          };
        };
      };
    };

    inertiaSsr = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        options = {
          frameJournalErrors = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Emit each formatted Node Inertia SSR failure as one JSON stderr record before journald splits physical lines.";
          };

          command = lib.mkOption {
            type = lib.types.str;
            default = "php artisan inertia:start-ssr";
            description = "Command used to start the Inertia SSR server.";
          };

          packages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [ ];
            description = "Additional packages to include in the Inertia SSR service environment.";
          };

          nodejs = lib.mkOption {
            type = lib.types.nullOr lib.types.package;
            default = pkgs.nodejs_24;
            description = "Node.js package used by the Inertia SSR service. Defaults to pkgs.nodejs_24 when null.";
          };
        };
      };
    };
  };

  config = {
    backup.paths = lib.mkDefault [ "${config.sharedDir}/storage/app" ];

    webRoot = lib.mkDefault "${config.currentDir}/public";

    # Derived from the site name so it stays stable when other sites are added.
    inertiaSsr.port = lib.mkDefault (
      20000
      + lib.mod (lib.fromHexString (builtins.substring 0 7 (builtins.hashString "sha256" name))) 10000
    );

    log.level = lib.mkDefault (
      if config.appEnv == "production" then
        "error"
      else if config.appEnv == "staging" then
        "warning"
      else
        "debug"
    );
  };
}
