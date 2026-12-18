{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  name = "web";
  siteCfg = config.services.ts1997.wordpressSite;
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
    inherit config lib siteCfg;
    phpSocket = config.languages.php.fpm.pools.${name}.socket;
  };
in
{
  imports = [ ./scripts ];

  options.services.ts1997.wordpressSite = lib.mkOption {
    type = util.submodule {
      imports = [
        ../options/app-options.base.nix
        ../options/app-options.devenv.nix
        ./options/wordpress-options.base.nix
        {
          _module.args.nginxPorts = {
            http = nginxPorts."${name}-http".value;
            https = nginxPorts."${name}-https".value;
          };
        }
        {
          appEnv = lib.mkOverride 900 "development";
        }
      ];
    };
    default = { };
    description = "WordPress site configuration";
  };

  config = lib.mkIf (siteCfg.enable) {
    env = defaultEnv // siteCfg.env;

    packages = [ (pkgs.wp-cli.override { php = siteCfg.phpPool.fullPackage; }) ];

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
      pools.${name} = builtins.removeAttrs siteCfg.phpPool [ "fullPackage" ];
    };

    # WordPress requires MySQL
    services.ts1997.mysql = lib.mkIf siteCfg.database.enable {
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

    services.ts1997.redis = lib.mkIf siteCfg.redis.enable {
      enable = siteCfg.redis.enable;
      servers.${name} = {
        enable = siteCfg.redis.enable;
      };
    };

    services.ts1997.mailpit = lib.mkIf siteCfg.mailpit.enable {
      enable = siteCfg.mailpit.enable;
      smtp.host = siteCfg.domain;
      ui.host = siteCfg.domain;
    };

    services.ts1997.opensearch = lib.mkIf siteCfg.opensearch.enable {
      enable = true;
    };

    processes = lib.mkIf (siteCfg.nodejs.enable && siteCfg.nodejs.script != null) {
      nodejs.exec = siteCfg.nodejs.script;
    };
  };
}
