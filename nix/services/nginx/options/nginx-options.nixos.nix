{
  lib,
  ...
}:
{
  options = {
    virtualHosts = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.attrsOf (
        lib.types.submodule {
          imports = [
            ./nginx-vhost-options.nixos.nix
          ];
        }
      );
    };

    basicAuthBypass = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "203.0.113.10" ];
      description = ''
        Client addresses that skip basic auth on every virtual host with `basicAuth`/`basicAuthFile`
        (e.g. the monitoring server, so its probes see the real status code).
        Other access rules (`deny`, `auth_basic off` locations) are unaffected.
      '';
    };

  };
}
