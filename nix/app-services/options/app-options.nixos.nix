{
  config,
  lib,
  name,
  ...
}:
{
  imports = [
    ../../monitoring/options/site-monitoring-options.nixos.nix
    ./openbao.nixos.nix
  ];

  options = {
    envSecretsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Path to a file containing environment variable secrets to be merged into the generated .env file.";
    };

    generateEnv = lib.mkEnableOption "Whether to generate the .env file for this application.";

    currentDir = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "Directory holding the live code: `<workingDir>/current` with `releases.enable`, otherwise `workingDir`.";
    };

    sharedDir = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "Directory holding data shared by all releases (.env, storage, uploads): `<workingDir>/shared` with `releases.enable`, otherwise `workingDir`.";
    };

    releases.enable = lib.mkEnableOption ''
      atomic (zero-downtime) deploys: the deploy workflows upload each deploy
      to `<workingDir>/releases/<id>` and switch the `<workingDir>/current`
      symlink to it. Until the first such deploy `current` points at
      `workingDir`, so the code deployed in place keeps serving
    '';

    user = lib.mkOption {
      type = lib.types.str;
      default = name;
      description = "The system user to run all application processes as.";
    };

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of SSH public keys to add to the user's authorized_keys file.";
    };

    forceWWW = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to force www prefix for this virtual host.";
    };

    phpPool = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        imports = [ ../../services/phpfpm/options/phpfpm-pool-options.nixos.nix ];

        config = {
          user = lib.mkDefault name;
        };
      };
    };

    backup = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        options = {
          enable = lib.mkEnableOption "restic backups of this site (see services.ts1997.restic)";

          paths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Paths to back up. Each app type sets sensible defaults.";
          };

          exclude = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Restic exclude patterns.";
          };

          database = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether to dump and back up the site's database (when database.enable is set). Disable for sites sharing another site's database.";
          };

          excludeTableData = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "rasters" ];
            description = "pgsql only: tables whose rows are left out of the backup's database dump (schema is kept). For large data that can be re-imported.";
          };
        };
      };
      default = { };
      description = "Backup configuration for the site.";
    };

    basicAuthFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/path/to/htpasswd";
      description = "Path to an htpasswd file to enable HTTP basic authentication for the site.";
    };

    basicAuth = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        user = "password";
      };
      description = "Basic auth users and passwords (stored in the Nix store); ignored when `basicAuthFile` is set.";
    };

    nginxCache = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        imports = [ ../../services/nginx/options/nginx-cache-options.nixos.nix ];
      };
      default = { };
      description = "Nginx FastCGI page cache configuration for this site.";
    };

    database = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.submodule {
        options = {
          # Database extensions to be installed if using PostgreSQL
          extensions = lib.mkOption {
            type =
              with lib.types;
              coercedTo
                (listOf (oneOf [
                  path
                  str
                ]))
                (items: _ignorePg: items)
                (
                  functionTo (
                    listOf (oneOf [
                      path
                      str
                    ])
                  )
                );
            default = _: [ ];
            example = lib.literalExpression "ps: with ps; [ postgis \"postgis_raster\" pg_repack ]";
            description = "PostgreSQL extensions to enable. Use package paths for installable extensions and strings for SQL extension names already provided by installed packages.";
          };
        };
      };
    };
  };

  config = {
    appUrl =
      if (config.forceWWW && !(lib.hasPrefix "www." config.domain)) then
        "https://www.${config.domain}"
      else
        "https://${config.domain}";

    extraAppUrls = map (domain: "https://${domain}") config.extraDomains;

    appEnv = lib.mkDefault "production";
    generateEnv = lib.mkDefault true;
    releases.enable = lib.mkDefault true;
    workingDir = lib.mkDefault "/var/lib/${name}";
    currentDir = if config.releases.enable then "${config.workingDir}/current" else config.workingDir;
    sharedDir = if config.releases.enable then "${config.workingDir}/shared" else config.workingDir;
    database = {
      name = lib.mkDefault name;
      user = lib.mkDefault name;
    };
  };
}
