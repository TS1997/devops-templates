{
  config,
  lib,
  pkgs,
  util,
  ...
}:
let
  cfg = config.services.ts1997.nginx;

  # Basic auth is off when the realm evaluates to "off"; usable as default in other `map`s too.
  basicAuthRealm = "$ts1997_basic_auth_realm";

  cacheHelpers = lib.mapAttrs (
    name: siteCfg:
    import ./fastcgi-cache.nixos.nix {
      inherit lib name;
      cacheCfg = siteCfg.cache;
    }
  ) cfg.virtualHosts;

  cachedVhosts = lib.filterAttrs (_: siteCfg: siteCfg.cache.enable) cfg.virtualHosts;

  cacheHttpConfig = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: _: cacheHelpers.${name}.httpConfig) cachedVhosts
  );

  basicAuthConfig =
    name: siteCfg:
    let
      userFile =
        if siteCfg.basicAuthFile != null then
          siteCfg.basicAuthFile
        else
          pkgs.writeText "${name}.htpasswd" (
            lib.concatMapAttrsStringSep "\n" (user: password: "${user}:{PLAIN}${password}") siteCfg.basicAuth
          );
    in
    lib.optionalString (siteCfg.basicAuthFile != null || siteCfg.basicAuth != { }) ''
      auth_basic ${basicAuthRealm};
      auth_basic_user_file ${userFile};
    '';
in
{
  options.services.ts1997.nginx = lib.mkOption {
    type = util.submodule {
      imports = [
        ./options/nginx-options.base.nix
        ./options/nginx-options.nixos.nix
      ];
    };
    default = { };
    description = "Nginx web server configuration.";
  };

  config = lib.mkMerge [
    # For every nginx on the host, also the ones other modules (OpenBao, Grafana) turn on.
    {
      services.nginx = {
        recommendedBrotliSettings = lib.mkDefault true;
        recommendedGzipSettings = lib.mkDefault true;
        recommendedOptimisation = lib.mkDefault true;
        recommendedTlsSettings = lib.mkDefault true;
      };
    }

    (lib.mkIf (cfg.enable) {
      warnings = lib.optionals (cfg.basicAuthBypass != [ ]) (
        lib.concatLists (
          lib.mapAttrsToList (
            name: _:
            let
              vhost = config.services.nginx.virtualHosts.${name};
            in
            lib.optional (vhost.basicAuth != { } || vhost.basicAuthFile != null)
              "services.nginx.virtualHosts.${name} sets basic auth itself, so services.ts1997.nginx.basicAuthBypass doesn't apply to it; set the site's basicAuth or basicAuthFile instead."
          ) cfg.virtualHosts
        )
      );

      users = {
        users = lib.mkMerge (
          lib.mapAttrsToList (name: siteCfg: {
            ${siteCfg.user}.extraGroups = [ "nginx" ];
            nginx.extraGroups = [ siteCfg.user ];
          }) cfg.virtualHosts
        );

        groups = lib.mkMerge (
          lib.mapAttrsToList (name: siteCfg: {
            ${siteCfg.user} = {
              members = [
                "nginx"
              ];
            };
          }) cfg.virtualHosts
        );
      };

      # nginx runs as a non-root user and is only reloaded (SIGHUP) on switch, so
      # its supplementary groups are frozen at start. Restart it when they change,
      # otherwise it can't read new sites' 0750 dirs (permission denied on assets).
      systemd.services.nginx.restartTriggers = [
        (lib.concatStringsSep "," config.users.users.${config.services.nginx.user}.extraGroups)
      ];

      networking.firewall = {
        enable = true;
        allowedTCPPorts = [
          80
          443
          25
          465
        ];
      };

      services.nginx = {
        enable = cfg.enable;
        enableReload = true;
        logError = "stderr";
        package = cfg.fullPackage;

        appendHttpConfig = ''
          geo ${basicAuthRealm} {
            default "secured";
            ${lib.concatMapStrings (address: "${address} off;\n") cfg.basicAuthBypass}
          }
          ${cacheHttpConfig}
        '';

        virtualHosts = lib.mkMerge [
          (lib.mapAttrs (
            name: siteCfg:
            let
              cache = cacheHelpers.${name};
            in
            {
              enableACME = true;
              forceSSL = true;
              serverName =
                if (siteCfg.forceWWW && !(lib.hasPrefix "www." siteCfg.serverName)) then
                  "www.${siteCfg.serverName}"
                else
                  siteCfg.serverName;
              serverAliases = siteCfg.serverAliases;
              root = siteCfg.root;
              extraConfig = basicAuthConfig name siteCfg + cache.serverConfig + siteCfg.extraConfig;
              locations =
                siteCfg.locations
                // cache.purgeLocations
                // {
                  "~ /\\.(?!well-known).*" = {
                    extraConfig = "deny all;";
                  };
                };
            }
          ) cfg.virtualHosts)

          # WWW redirects
          (lib.mkMerge (
            lib.mapAttrsToList (
              name: siteCfg:
              lib.optionalAttrs siteCfg.forceWWW {
                "${name}-redirect" = {
                  serverName = siteCfg.serverName;
                  enableACME = true;
                  forceSSL = true;
                  locations."/".return = "301 https://www.${siteCfg.serverName}$request_uri";
                };
              }
            ) cfg.virtualHosts
          ))
        ];
      };
    })
  ];
}
