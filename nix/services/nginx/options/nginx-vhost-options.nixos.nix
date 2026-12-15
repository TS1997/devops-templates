{
  lib,
  name,
  ...
}:
{
  options = {
    user = lib.mkOption {
      type = lib.types.str;
      default = name;
      description = "The system user to run the nginx worker processes as.";
    };

    forceWWW = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to force www prefix for this virtual host.";
    };

    basicAuthFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/path/to/htpasswd";
      description = "Path to an htpasswd file for HTTP basic authentication on this virtual host.";
    };

    basicAuth = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        user = "password";
      };
      description = "Basic auth users and passwords (stored in the Nix store); ignored when `basicAuthFile` is set.";
    };

    cache = lib.mkOption {
      type = lib.types.submodule {
        imports = [ ./nginx-cache-options.nixos.nix ];
      };
      default = { };
      description = "Nginx FastCGI page cache configuration for this virtual host.";
    };
  };

  config = {
    root = lib.mkDefault "/var/lib/${name}/public";
  };
}
