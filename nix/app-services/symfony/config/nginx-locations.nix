{
  config,
  siteCfg,
  phpSocket,
  fastcgiCacheConfig ? "",
}:
let
  nginxPackage = config.services.ts1997.nginx.fullPackage;
in
{
  "/" = {
    tryFiles = "$uri $uri/ /index.php$is_args$args";
  };

  "~ ^/index\\.php(/|$)" = {
    extraConfig = ''
      fastcgi_pass unix:${phpSocket};
      include ${nginxPackage}/conf/fastcgi_params;
      # Resolved path, so PHP (and OPcache) see the live release after a
      # switch of the `current` symlink.
      fastcgi_param SCRIPT_FILENAME $realpath_root$fastcgi_script_name;
      fastcgi_param DOCUMENT_ROOT $realpath_root;
      fastcgi_hide_header X-Powered-By;
      fastcgi_read_timeout ${toString (siteCfg.maxExecutionTime + 60)}s;
      fastcgi_buffer_size 128k;
      fastcgi_buffers 16 64k;
      ${fastcgiCacheConfig}
      fastcgi_busy_buffers_size 256k;
      internal;
    '';
  };

  # Only the front controller is executable; excludes it since NixOS sorts locations by name.
  "~ ^/(?!index\\.php(/|$)).*\\.php$" = {
    extraConfig = "return 404;";
  };
}
