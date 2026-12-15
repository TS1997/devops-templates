{ lib, ... }:
{
  options = {
    enable = lib.mkEnableOption "Nginx FastCGI page caching for this virtual host.";

    zoneName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "FastCGI cache zone name. Defaults to a sanitized zone name derived from the virtual host name.";
    };

    path = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Directory for FastCGI cache files. Defaults to `/var/cache/nginx/<zoneName>`.";
    };

    keysZoneSize = lib.mkOption {
      type = lib.types.str;
      default = "10m";
      description = "Shared memory size allocated for cache keys metadata (`keys_zone=<name>:<size>`).";
    };

    maxSize = lib.mkOption {
      type = lib.types.str;
      default = "256m";
      description = "Maximum disk size for this site's FastCGI cache (`max_size=`).";
    };

    inactive = lib.mkOption {
      type = lib.types.str;
      default = "60m";
      description = "Time after which unaccessed cached entries are evicted (`inactive=`).";
    };

    httpCodesCacheDuration = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      # 302 is left out: `wp_redirect()` defaults to 302 and is often per-user.
      default = {
        "200 301" = "60m";
      };
      example = {
        "200 301" = "1d";
        "404" = "1m";
      };
      description = "Map of HTTP status code groups to `fastcgi_cache_valid` durations.";
    };

    key = lib.mkOption {
      type = lib.types.str;
      default = "$scheme$request_method$host$request_uri";
      description = "Nginx `fastcgi_cache_key` expression. Keep `$host` so multi-domain sites do not collide.";
    };

    ignoreHeaders = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "Cache-Control"
        "Expires"
      ];
      description = ''
        Upstream response headers ignored by Nginx when deciding cacheability (`fastcgi_ignore_headers`).
        Empty by default so `Cache-Control`, `Expires`, and `Set-Cookie` are respected.
        WordPress sites typically ignore `Cache-Control` and `Expires` and rely on `bypassCookies`/`bypassUris`.
      '';
    };

    bypassQueryString = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Bypass the cache whenever the request has a non-empty query string.";
    };

    bypassUris = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "/wp-admin/"
        "/checkout/"
      ];
      description = "Regular expressions matched case-insensitively against `$request_uri` to bypass the cache.";
    };

    bypassCookies = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "wordpress_logged_in_"
        "wp-postpass_"
      ];
      description = "Regular expressions matched case-insensitively against `$http_cookie` to bypass the cache.";
    };

    useStale = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "error"
        "timeout"
        "updating"
        "invalid_header"
        "http_500"
        "http_503"
      ];
      description = "Conditions under which stale cached responses may be served (`fastcgi_cache_use_stale`).";
    };

    lock = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable `fastcgi_cache_lock` so concurrent misses for the same key wait for one upstream request.";
    };

    backgroundUpdate = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable `fastcgi_cache_background_update` to refresh expired items asynchronously while serving stale.";
    };

    addStatusHeader = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Add `X-FastCGI-Cache: $upstream_cache_status` response header on cached PHP responses.";
    };

    purge = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Expose localhost-only cache purge locations (`ngx_cache_purge`):
          `~ ^/purge(/.*)` purges a single key (or prefix with trailing `*`),
          and `= /purge-all` clears the entire site zone.
        '';
      };

      allow = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "127.0.0.1"
          "::1"
        ];
        description = "Client IP addresses or CIDRs allowed to call the purge endpoints.";
      };

      pathPrefix = lib.mkOption {
        type = lib.types.str;
        default = "/purge";
        description = "URI prefix for single/wildcard cache purges (exact match `<pathPrefix>-all` purges the whole zone).";
      };
    };
  };
}
