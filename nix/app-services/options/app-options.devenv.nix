{
  config,
  lib,
  util,
  nginxPorts,
  ...
}:
let
  inherit (lib) types mkOption mkEnableOption;
in
{
  imports = [
    ./app-hosts.devenv.nix
    ./app-secrets.devenv.nix
  ];

  options = {
    port = mkOption {
      type = types.int;
      default = 8080;
      description = "The port that the application will be served on.";
    };

    sslPort = mkOption {
      type = types.int;
      default = 5443;
      description = "The SSL port that the application will be served on.";
    };

    enableSsl = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable SSL for the application.";
    };

    composer = {
      install.enable = mkEnableOption "Enable automatic Composer installation in development shell.";
      auth.enable = mkEnableOption "Credentials for the shared Composer registries (packages.ts1997.com, packages.bravomedia.se), combined into COMPOSER_AUTH. See services.ts1997.secrets.composer.";
    };

    nodejs = mkOption {
      type = util.submodule {
        imports = [ ../../services/nodejs/options/nodejs-options.devenv.nix ];

        config = {
          enable = lib.mkDefault true;
          install.enable = lib.mkDefault true;
          script = lib.mkDefault "npm run dev";
        };
      };
      default = { };
      description = "Node.js configuration for the application.";
    };

    database = mkOption {
      # Use types.submodule here instead of util.submodule to avoid circular dependency
      type = types.submodule {
        options = {
          password = mkOption {
            type = types.str;
            default = "1234";
            description = "The password for the database user.";
          };

          admin.enable = mkEnableOption "Enable database admin user interface for the application.";

          # Database extensions to be installed if using PostgreSQL
          extensions = mkOption {
            type =
              with types;
              nullOr (
                functionTo (
                  listOf (oneOf [
                    package
                    str
                  ])
                )
              );
            default = null;
            example = extensions: [
              extensions.pg_cron
              extensions.postgis
              "postgis_raster"
              extensions.timescaledb
            ];
            description = "PostgreSQL extensions to enable. Use packages for installable extensions and strings for SQL extension names already provided by installed packages.";
          };
        };

        config = {
          admin.enable = lib.mkDefault true;
        };
      };
    };

    mailpit.enable = mkEnableOption "Enable Mailpit service for email testing.";
  };

  config = {
    appUrl =
      if (config.enableSsl) then
        "https://${config.domain}:${toString nginxPorts.https}"
      else
        "http://${config.domain}:${toString nginxPorts.http}";

    extraAppUrls = map (
      domain:
      if (config.enableSsl) then
        "https://${domain}:${toString nginxPorts.https}"
      else
        "http://${domain}:${toString nginxPorts.http}"
    ) config.extraDomains;

    appEnv = lib.mkDefault "local";
    composer = {
      install.enable = lib.mkDefault true;
      auth.enable = lib.mkDefault true;
    };
    workingDir = lib.mkDefault util.values.devenvRoot;
    database.user = lib.mkDefault "admin";
    mailpit.enable = lib.mkDefault true;
  };
}
