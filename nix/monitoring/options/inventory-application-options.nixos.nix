{ lib, ... }:
{
  options = {
    name = lib.mkOption {
      type = lib.types.str;
      description = "Application name, used as `application` label.";
    };

    framework = lib.mkOption {
      type = lib.types.str;
      description = "What the application runs on, used as `framework` label.";
    };

    environment = lib.mkOption {
      type = lib.types.str;
      description = "Environment label.";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Domain the application is served on.";
    };

    database = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Name of the application's MySQL or PostgreSQL database, if any.";
    };

    components = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Components (services) the application uses, detected from the host configuration.";
    };

    units = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "systemd services in the application's slice, mapped to their component.";
    };

    probe = {
      url = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "URL the blackbox exporter probes; empty means not probed.";
      };

      validStatusCodes = lib.mkOption {
        type = lib.types.listOf lib.types.int;
        default = [ ];
        description = "Status codes that count as up; empty means any 2xx.";
      };
    };

    directory = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Directory measured by the disk usage collector (only known on the host itself).";
    };
  };
}
