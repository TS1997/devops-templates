{ config, lib, ... }:
{
  options.monitoring = lib.mkOption {
    type = lib.types.submodule {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether the site is added to the monitoring application inventory.";
        };

        environment = lib.mkOption {
          type = lib.types.str;
          default = config.appEnv or "production";
          defaultText = lib.literalExpression ''appEnv or "production"'';
          description = "Environment label of the site in monitoring.";
        };

        http = lib.mkOption {
          type = lib.types.submodule { imports = [ ./http-check-options.nixos.nix ]; };
          default = { };
          description = "HTTPS availability check of the site.";
        };

        apdex = lib.mkOption {
          type = lib.types.submodule { imports = [ ./apdex-options.nixos.nix ]; };
          default = { };
          description = "Apdex score of the site's requests.";
        };

        frontend = lib.mkOption {
          type = lib.types.submodule {
            options = {
              enable = lib.mkEnableOption ''
                browser (JavaScript) error collection: nginx passes `/_faro/collect` to an Alloy receiver of
                the site that ships to Loki, and the site reports to it with @ts1997/error-tracking
                (`ERROR_TRACKING_URL` in the generated .env); needs `services.ts1997.monitoring.node.logs`'';

              sourcemaps = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
                example = {
                  "/build/" = "/var/lib/example/current/public/build";
                };
                description = "Directories holding the source maps of the scripts below each URL path, so stack traces show the original source. With any set, nginx answers `.map` requests with 404.";
              };
            };
          };
          default = { };
          description = "Browser error collection for the site.";
        };
      };
    };
    default = { };
    description = "Monitoring settings for the site.";
  };
}
