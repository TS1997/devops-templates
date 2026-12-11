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
      };
    };
    default = { };
    description = "Monitoring settings for the site.";
  };
}
