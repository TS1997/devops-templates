{
  config,
  options,
  lib,
  pkgs,
  util,
  ...
}:
let
  sites = lib.filterAttrs (_: siteCfg: siteCfg.enable) config.services.ts1997.laravelSites;

  mysqlSites = lib.filterAttrs (
    name: siteCfg: siteCfg.database.enable && siteCfg.database.driver == "mysql"
  ) sites;

  pgsqlSites = lib.filterAttrs (
    name: siteCfg: siteCfg.database.enable && siteCfg.database.driver == "pgsql"
  ) sites;

  redisSites = lib.filterAttrs (name: siteCfg: siteCfg.redis.enable) sites;

  databaseSites = lib.filterAttrs (name: siteCfg: siteCfg.database.enable) sites;

  backupSites = lib.filterAttrs (name: siteCfg: siteCfg.backup.enable) sites;

  dbDumps = lib.mapAttrs (
    name: siteCfg:
    import ../../utils/db-dump.nixos.nix {
      inherit
        config
        lib
        pkgs
        name
        ;
      databases = [ { inherit (siteCfg.database) driver name; } ];
    }
  ) databaseSites;

  mkDefaultEnv =
    name: siteCfg:
    import ./config/default-env.nix {
      inherit
        config
        lib
        name
        siteCfg
        ;
    };

  mkLocations =
    name: siteCfg:
    let
      cache = import ../../services/nginx/fastcgi-cache.nixos.nix {
        inherit lib name;
        cacheCfg = siteCfg.nginxCache;
      };
    in
    import ./config/nginx-locations.nix {
      inherit config siteCfg;
      phpSocket = config.services.phpfpm.pools.${name}.socket;
      fastcgiCacheConfig = cache.phpLocationConfig;
    };

  # Applied on boot and on every switch. `Z` re-owns (and re-modes) recursively;
  # bootstrap/ gets its own rule so it isn't created as root.
  mkTmpfilesRules =
    siteCfg:
    let
      dir = siteCfg.workingDir;
      shared = siteCfg.sharedDir;
      owner = "${siteCfg.user} ${siteCfg.user}";
    in
    import ../../utils/release-dirs.nixos.nix { inherit siteCfg; }
    ++ [
      "d ${shared}/storage 0770 ${owner} -"
      "Z ${shared}/storage 0770 ${owner} -"
    ]
    # With releases every release has its own bootstrap/cache.
    ++ lib.optionals (!siteCfg.releases.enable) [
      "d ${dir}/bootstrap - ${owner} -"
      "Z ${dir}/bootstrap - ${owner} -"
      "d ${dir}/bootstrap/cache 0770 ${owner} -"
      "Z ${dir}/bootstrap/cache 0770 ${owner} -"
    ];
in
{
  imports = [
    (import ../../modules/users.nixos.nix {
      inherit sites;
    })
    ./submodules/laravel-scheduler.nixos.nix
    ./submodules/laravel-queue-worker.nixos.nix
    ./submodules/laravel-inertia-ssr.nixos.nix
    ./submodules/laravel-artisan.nixos.nix
  ];

  options.services.ts1997.laravelSites = lib.mkOption {
    type = lib.types.attrsOf (
      util.submodule {
        imports = [
          ../options/app-options.base.nix
          ../options/app-options.nixos.nix
          ./options/laravel-options.base.nix
          ./options/laravel-options.nixos.nix
        ];
      }
    );
    default = { };
    description = "Laravel application configuration";
  };

  config = lib.mkMerge [
    # Only when the host imports agenix-rekey.
    (lib.optionalAttrs (options ? age.generators) {
      age.generators.laravel-app-keys =
        { pkgs, ... }:
        ''
          cat <<EOF
          APP_KEY=base64:$(${pkgs.openssl}/bin/openssl rand -base64 32)
          EOF
        '';
    })

    (lib.mkIf (sites != { }) {
      systemd.tmpfiles.rules = lib.concatMap mkTmpfilesRules (lib.attrValues sites);

      system.activationScripts = lib.mkMerge (
        lib.mapAttrsToList (
          name: siteCfg:
          lib.mkIf (siteCfg.generateEnv) {
            "generate-env-${name}" = (
              import ../../utils/generate-env.nixos.nix {
                inherit lib pkgs siteCfg;
                defaultEnv = (mkDefaultEnv name siteCfg);
              }
            );
          }
        ) sites
      );

      services.ts1997.nginx = {
        enable = true;
        virtualHosts = lib.mapAttrs (name: siteCfg: {
          cache = siteCfg.nginxCache;
          serverName = siteCfg.domain;
          serverAliases = siteCfg.extraDomains;
          root = siteCfg.webRoot;
          forceWWW = siteCfg.forceWWW;
          basicAuthFile = siteCfg.basicAuthFile;
          basicAuth = siteCfg.basicAuth;
          user = siteCfg.user;
          locations = mkLocations name siteCfg;
        }) sites;
      };

      services.ts1997.phpfpm = {
        enable = true;
        pools = lib.mapAttrs (name: siteCfg: builtins.removeAttrs siteCfg.phpPool [ "fullPackage" ]) sites;
      };

      services.ts1997.mysql = lib.mkIf (mysqlSites != { }) {
        enable = true;
        databases = lib.mapAttrsToList (_: siteCfg: {
          name = siteCfg.database.name;
          user = siteCfg.database.user;
        }) mysqlSites;
      };

      services.ts1997.pgsql = lib.mkIf (pgsqlSites != { }) {
        enable = true;
        databases = lib.mapAttrsToList (_: siteCfg: {
          name = siteCfg.database.name;
          user = siteCfg.database.user;
          extensions = siteCfg.database.extensions;
        }) pgsqlSites;
      };

      services.ts1997.redis = lib.mkIf (redisSites != { }) {
        enable = true;
        servers = lib.mapAttrs (name: siteCfg: {
          enable = siteCfg.redis.enable;
          user = name;
        }) redisSites;
      };

      services.ts1997.restic.jobs = lib.mapAttrs (name: siteCfg: {
        inherit (siteCfg.backup) paths exclude;
        databases = lib.optional (siteCfg.database.enable && siteCfg.backup.database) {
          inherit (siteCfg.database) driver name;
          inherit (siteCfg.backup) excludeTableData;
        };
      }) backupSites;

      environment.systemPackages = lib.attrValues dbDumps;

      # Lets pull-app-db connect as the site's user instead of root.
      security.sudo.extraRules = lib.mapAttrsToList (name: dbDump: {
        users = [ sites.${name}.user ];
        commands = [
          {
            command = "${lib.getExe dbDump} \"\"";
            options = [ "NOPASSWD" ];
          }
        ];
      }) dbDumps;
    })
  ];
}
