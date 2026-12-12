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
        Status codes that count as up. Empty means any 2xx. Redirects are followed.
        Basic auth on ts1997 sites is skipped for the monitoring server (`node.probeFrom`), so it
        doesn't need a 401 here; set e.g. `[ 302 403 ]` for sites behind Cloudflare Access.
      '';
    };

    certificateFromHost = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the check sees the certificate this host's ACME issues, so its renewal can be watched.
        Set to false when a CDN or proxy serves its own certificate; only its expiry is shown then.
      '';
    };
  };
}
