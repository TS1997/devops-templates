{ lib, ... }:
{
  options = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether the monitoring server probes the application over HTTPS (blackbox exporter).";
    };

    path = lib.mkOption {
      type = lib.types.str;
      default = "/";
      description = "Path that is requested.";
    };

    validStatusCodes = lib.mkOption {
      type = lib.types.listOf lib.types.int;
      default = [ ];
      example = [
        200
        401
      ];
      description = ''
        Status codes that count as up. Empty means any 2xx, or 401 for sites whose nginx
        virtual host has `basicAuth`/`basicAuthFile`. Redirects are followed.
        Set e.g. `[ 401 ]` for other basic auth setups or `[ 302 403 ]` behind Cloudflare Access.
      '';
    };
  };
}
