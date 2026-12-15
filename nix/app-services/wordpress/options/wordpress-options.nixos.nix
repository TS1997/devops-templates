{ config, lib, ... }:
{
  options = {
    uploadsDir = lib.mkOption {
      type = lib.types.str;
      default =
        # Releases link public/content/uploads to the same path in sharedDir.
        if config.releases.enable then
          "${config.sharedDir}/public/content/uploads"
        else
          "${config.webRoot}/content/uploads";
      defaultText = lib.literalExpression ''
        if releases.enable then "''${sharedDir}/public/content/uploads" else "''${webRoot}/content/uploads"
      '';
      description = "Absolute path to the WordPress uploads directory. Must match the path set in the site's .env (e.g. via UPLOADS_PATH or a custom wp-config value).";
    };

    opensearch.syncSchedule = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "daily";
      example = "*-*-* 03:00:00";
      description = "systemd OnCalendar expression for a full ElasticPress sync. Missing indices are always created shortly after boot/deploy; set to null to skip the scheduled sync.";
    };
  };

  config = {
    backup.paths = lib.mkDefault [ config.uploadsDir ];

    webRoot = lib.mkDefault "${config.currentDir}/public";

    # WordPress does not emit `Cache-Control: public` by default, so FastCGI
    # caching ignores `Cache-Control`/`Expires` and relies on cookie + URI
    # bypasses (still respecting `Set-Cookie` to avoid leaking sessions).
    nginxCache = {
      ignoreHeaders = lib.mkDefault [
        "Cache-Control"
        "Expires"
      ];
      bypassUris = lib.mkDefault [
        "/wp-admin/"
        "/xmlrpc\\.php"
        "/wp-.*\\.php"
        "/feed/"
        "/wp-json/"
        "index\\.php"
        "sitemap(_index)?\\.xml"
        "/cart/"
        "/basket/"
        "/checkout/"
        "/my-account/"
      ];
      bypassCookies = lib.mkDefault [
        "comment_author"
        "wordpress_[a-f0-9]+"
        "wp-postpass"
        "wordpress_no_cache"
        "wordpress_logged_in"
        "edd_items_in_cart"
        "woocommerce_items_in_cart"
        "woocommerce_cart_hash"
        "wp_woocommerce_session_"
      ];
    };
  };
}
