{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  name = "web";
  siteCfg = config.services.ts1997.laravelSite;
  nginxPorts = config.processes.nginx.ports;

  defaultEnv = import ./config/default-env.nix {
    inherit
      config
      lib
      name
      siteCfg
      ;
  };

  locations = import ./config/nginx-locations.nix {
    inherit config siteCfg;
    phpSocket = config.languages.php.fpm.pools.${name}.socket;
  };

  dbProcessDeps = lib.optionals siteCfg.database.enable [
    (
      if siteCfg.database.driver == "mysql" then "devenv:processes:mysql" else "devenv:processes:postgres"
    )
  ];

  migrateDeps = lib.optionals siteCfg.database.enable [ "laravel:migrate" ];
in
{
  options.services.ts1997.laravelSite = lib.mkOption {
    type = util.submodule {
      imports = [
        ../options/app-options.base.nix
        ../options/app-options.devenv.nix
        ./options/laravel-options.base.nix
        ./options/laravel-options.devenv.nix
        {
          _module.args.nginxPorts = {
            http = nginxPorts."${name}-http".value;
            https = nginxPorts."${name}-https".value;
          };
        }
      ];
    };
    default = { };
    description = "Laravel application configuration";
  };

  config = lib.mkIf (siteCfg.enable) {
    dotenv.disableHint = true;

    env = defaultEnv // siteCfg.env;

    services.ts1997.nodejs = siteCfg.nodejs;

    services.ts1997.openbao = siteCfg.openbao;
    services.ts1997.secrets = lib.mkMerge [
      siteCfg.secrets
      { composer.useSharedBuildSecrets = siteCfg.composer.auth.enable; }
    ];

    services.ts1997.nginx = {
      enable = true;
      virtualHosts.${name} = {
        serverName = siteCfg.domain;
        serverAliases = siteCfg.extraDomains;
        root = siteCfg.webRoot;
        port = siteCfg.port;
        sslPort = siteCfg.sslPort;
        enableSsl = siteCfg.enableSsl;
        locations = locations;
      };
    };

    services.ts1997.phpfpm = {
      enable = true;
      basePackage = siteCfg.phpPool.basePackage;
      extensions = siteCfg.phpPool.extensions;
      composer.install.enable = siteCfg.composer.install.enable;
      pools.${name} = builtins.removeAttrs siteCfg.phpPool [ "fullPackage" ];
    };

    services.ts1997.mysql = lib.mkIf (siteCfg.database.enable && siteCfg.database.driver == "mysql") {
      enable = true;
      package = siteCfg.database.package;
      databases = [
        {
          name = siteCfg.database.name;
          user = siteCfg.database.user;
          password = siteCfg.database.password;
        }
      ];
      phpMyAdmin = {
        enable = siteCfg.database.admin.enable;
        host = siteCfg.domain;
      };
    };

    services.ts1997.pgsql = lib.mkIf (siteCfg.database.enable && siteCfg.database.driver == "pgsql") {
      enable = true;
      package = siteCfg.database.package;
      databases = [
        {
          name = siteCfg.database.name;
          user = siteCfg.database.user;
          extensions = siteCfg.database.extensions;
        }
      ];
      pgAdmin = {
        enable = siteCfg.database.admin.enable;
        host = siteCfg.domain;
      };
    };

    services.ts1997.redis = lib.mkIf (siteCfg.redis.enable) {
      enable = siteCfg.redis.enable;
      servers.${name} = {
        enable = siteCfg.redis.enable;
      };
    };

    services.ts1997.mailpit = lib.mkIf (siteCfg.mailpit.enable) {
      enable = siteCfg.mailpit.enable;
      smtp.host = siteCfg.domain;
      ui.host = siteCfg.domain;
    };

    tasks."laravel:migrate" = lib.mkIf siteCfg.database.enable {
      exec = "php artisan migrate";
      # Skip when the migrations table already exists (migrate:status exits non-zero otherwise)
      status = "php artisan migrate:status > /dev/null 2>&1";
      after = dbProcessDeps;
    };

    processes = lib.mkMerge [
      (lib.mkIf (siteCfg.nodejs.enable && siteCfg.nodejs.script != null) {
        nodejs.exec = siteCfg.nodejs.script;
      })

      (lib.mkIf (siteCfg.scheduler.enable) {
        scheduler = {
          exec = "php artisan schedule:work";
          after = migrateDeps;
        };
      })

      (lib.mkIf (siteCfg.generate-types.enable) {
        ts-transformer.exec = "php artisan typescript:transform --watch";
        ziggy-types.exec = "${pkgs.watchexec}/bin/watchexec -w routes -w config -e php --on-busy-update=queue -- 'php artisan ziggy:generate resources/js/types/ziggy.d.ts --types-only && if [ -x node_modules/.bin/prettier ]; then node_modules/.bin/prettier --write resources/js/types/ziggy.d.ts; fi'";
      })

      (lib.mkIf (siteCfg.queue.enable) {
        queue = {
          exec = ''
            while true; do
              php artisan queue:work ${siteCfg.queue.connection} \
                --timeout=${toString siteCfg.queue.timeout} \
                --sleep=${toString siteCfg.queue.sleep} \
                --tries=${toString siteCfg.queue.tries} \
                --max-jobs=${toString siteCfg.queue.maxJobs} \
                --max-time=${toString siteCfg.queue.maxTime}
              echo "Queue worker exited — restarting…"
            done
          '';
          restart.on = "always";
          after = migrateDeps ++ lib.optionals siteCfg.redis.enable [ "devenv:processes:redis" ];
        };
      })
    ];

    scripts = {
      run-tests.exec = ''
        # Load environment variables from phpunit.xml
        while IFS= read -r line; do
          name=$(echo "$line" | sed -En 's/.*name="([^"]+)".*/\1/p')
          value=$(echo "$line" | sed -En 's/.*value="([^"]*)".*/\1/p')

          if [ -n "$name" ]; then
            export "$name"="$value"
          fi
        done < <(grep -E '<env[[:space:]]+name=' phpunit.xml)

        # Run the tests
        php artisan test "$@"
      '';
    };
  };
}
