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
      description = "Domain the application is served on.";
    };
  };
}
