{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.logs.enable;
  faro = import ./faro-config.nixos.nix {
    inherit lib pkgs;
    inherit (cfg) applications;
  };
in
{
  config = lib.mkMerge [
    (lib.mkIf (enabled && faro.apps != [ ]) {
      services.nginx.appendHttpConfig = ''
        limit_req_zone $binary_remote_addr zone=ts1997_faro:10m rate=10r/s;
      '';

      services.nginx.virtualHosts = lib.listToAttrs (
        map (
          app:
          lib.nameValuePair app.name {
            locations = {
              "= /_faro/collect".extraConfig = ''
                limit_req zone=ts1997_faro burst=20 nodelay;
                limit_req_status 429;
                client_max_body_size 1m;
                proxy_pass http://127.0.0.1:${toString app.faroPort}/collect;
              '';
            }
            // lib.optionalAttrs (app.frontend.sourcemaps != [ ]) {
              "~ \\.map$".return = "404";
            };
          }
        ) faro.apps
      );
    })

    {
      assertions = map (app: {
        assertion = enabled && config.services.ts1997.nginx.virtualHosts ? ${app.name};
        message = "Site ${app.name} sets monitoring.frontend.enable, which needs services.ts1997.monitoring.node.enable and logs.enable and an nginx virtual host named after the site.";
      }) (lib.filter (app: app.frontend.enable) cfg.applications);
    }
  ];
}
