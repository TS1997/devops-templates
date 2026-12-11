{ lib, ... }:
{
  options = {
    name = lib.mkOption {
      type = lib.types.str;
      description = "Application name, used as `application` label.";
    };

    framework = lib.mkOption {
      type = lib.types.str;
      example = "matomo";
      description = "What the application runs on.";
    };

    environment = lib.mkOption {
      type = lib.types.str;
      default = "production";
      description = "Environment label.";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Domain the application is served on. Applications without a domain aren't probed.";
    };

    database = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Name of the application's MySQL or PostgreSQL database; empty uses a ts1997 database named after the application, if there is one.";
    };

    http = lib.mkOption {
      type = lib.types.submodule { imports = [ ../../options/http-check-options.nixos.nix ]; };
      default = { };
      description = "HTTPS availability check of the application.";
    };

    apdex = lib.mkOption {
      type = lib.types.submodule { imports = [ ../../options/apdex-options.nixos.nix ]; };
      default = { };
      description = "Apdex score of the application's requests.";
    };
  };
}
