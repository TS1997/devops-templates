{
  config,
  lib,
  siteCfg,
  phpSocket,
  fastcgiCacheConfig ? "",
  ...
}:
let
  nginxPackage = config.services.ts1997.nginx.fullPackage;
  fallbacks = siteCfg.assetFallbackUrls;
  hasFallbacks = builtins.length fallbacks > 0;

  fallbackLocationName = "@assetFallback";

  defaultFallback = lib.findFirst (
    fallback: (fallback.hosts or [ ]) == [ ]
  ) (builtins.head fallbacks) fallbacks;
  hostFallbacks = builtins.filter (fallback: (fallback.hosts or [ ]) != [ ]) fallbacks;

  hostDispatchConfig = lib.concatMapStringsSep "\n" (
    fallback:
    lib.concatMapStringsSep "\n" (
      host: ''if ($host = "${host}") { set $assetFallbackUrl "${fallback.url}"; }''
    ) fallback.hosts
  ) hostFallbacks;
in
{
  "/" = {
    tryFiles = "$uri $uri/ /index.php?$args";
  };

  # Excludes uploads since NixOS sorts locations by name, which would shadow the deny below.
  "~ ^(?!/wp-content/uploads/).*\\.php$" = {
    extraConfig = ''
      fastcgi_pass unix:${phpSocket};
      include ${nginxPackage}/conf/fastcgi_params;
      # Resolved path, so PHP (and OPcache) see the live release after a
      # switch of the `current` symlink.
      fastcgi_param SCRIPT_FILENAME $realpath_root$fastcgi_script_name;
      fastcgi_param DOCUMENT_ROOT $realpath_root;
      fastcgi_index index.php;
      fastcgi_hide_header X-Powered-By;
      ${fastcgiCacheConfig}
      fastcgi_read_timeout ${toString (siteCfg.maxExecutionTime + 60)}s;
    '';
  };

  # Deny access to sensitive WordPress files
  "~ /\\.ht" = {
    extraConfig = ''
      deny all;
    '';
  };

  "~ ^/wp-content/uploads/.*\\.php$" = {
    extraConfig = ''
      deny all;
    '';
  };
}
// (
  if hasFallbacks then
    {
      "~* \\.(?:jpg|jpeg|gif|pdf|png|webp|ico|cur|gz|svg|mp4|mp3|ogg|ogv|webm|htc)$" = {
        extraConfig = ''
          expires 1y;
          access_log off;
          add_header Access-Control-Allow-Origin *;
          add_header X-Frame-Options SAMEORIGIN;
          add_header X-Content-Type-Options nosniff;
          try_files $uri ${fallbackLocationName};
        '';
      };
    }
    // {
      "${fallbackLocationName}" = {
        extraConfig = ''
          resolver 8.8.8.8;
          proxy_ssl_server_name on;
          set $assetFallbackUrl "${defaultFallback.url}";
          ${hostDispatchConfig}
          proxy_pass $assetFallbackUrl$request_uri;
          proxy_redirect http:// https://;
        '';
      };
    }
  else
    { }
)
