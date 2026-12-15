{
  lib,
  name,
  cacheCfg,
}:
let
  # Zone names are used in nginx identifiers and cache directory names.
  sanitize = value: lib.replaceStrings [ "." "-" "/" " " ] [ "_" "_" "_" "_" ] value;

  zoneName = if cacheCfg.zoneName != null then cacheCfg.zoneName else "fcgi_${sanitize name}";
  cachePath = if cacheCfg.path != null then cacheCfg.path else "/var/cache/nginx/${zoneName}";
  skipVar = "$ts1997_skip_cache_${sanitize name}";
  # Location captures are URL-decoded; the cache key uses the raw `$request_uri`.
  purgeUriVar = "$ts1997_purge_uri_${sanitize name}";

  joinPatterns = patterns: lib.concatStringsSep "|" patterns;

  # Double-quoted nginx strings only need `"` escaped; leaving regex escapes like `\.` intact.
  escapeNginxDoubleQuoted = value: lib.replaceStrings [ "\"" ] [ "\\\"" ] value;

  # Matches the default `$scheme$request_method$host$request_uri` key format;
  # single/prefix purge replaces `$request_uri` with the raw URI after the purge
  # prefix and always purges GET entries (the cached method). Use `${scheme}` so nginx
  # does not parse `$schemeGET` as a variable named `schemeGET`.
  purgeKeyExpression =
    let
      methodNormalized =
        lib.replaceStrings [ "$scheme$request_method" "$request_method" ] [ "\${scheme}GET" "GET" ]
          cacheCfg.key;
    in
    lib.replaceStrings [ "$request_uri" ] [ purgeUriVar ] methodNormalized;

  httpConfig = lib.optionalString cacheCfg.enable (
    ''
      fastcgi_cache_path ${cachePath} levels=1:2 keys_zone=${zoneName}:${cacheCfg.keysZoneSize} inactive=${cacheCfg.inactive} max_size=${cacheCfg.maxSize};
    ''
    + lib.optionalString cacheCfg.purge.enable ''
      map $request_uri ${purgeUriVar} {
        "~^${escapeNginxDoubleQuoted (lib.escapeRegex cacheCfg.purge.pathPrefix)}(/.*)$" $1;
      }
    ''
  );

  # Server level: decides once per request whether to skip the cache.
  # The status header is here too; an `add_header` inside a location would drop the vhost's other headers.
  serverConfig = lib.optionalString cacheCfg.enable (
    lib.concatStringsSep "\n" (
      lib.filter (line: line != "") [
        "set ${skipVar} 0;"
        "if ($request_method !~ ^(GET|HEAD)$) { set ${skipVar} 1; }"
        (lib.optionalString cacheCfg.bypassQueryString ''if ($query_string != "") { set ${skipVar} 1; }'')
        (lib.optionalString (cacheCfg.bypassUris != [ ])
          ''if ($request_uri ~* "${escapeNginxDoubleQuoted (joinPatterns cacheCfg.bypassUris)}") { set ${skipVar} 1; }''
        )
        (lib.optionalString (cacheCfg.bypassCookies != [ ])
          ''if ($http_cookie ~* "${escapeNginxDoubleQuoted (joinPatterns cacheCfg.bypassCookies)}") { set ${skipVar} 1; }''
        )
        (lib.optionalString cacheCfg.addStatusHeader "add_header X-FastCGI-Cache $upstream_cache_status always;")
      ]
    )
    + "\n"
  );

  validLines = lib.mapAttrsToList (
    statusCodes: duration: "fastcgi_cache_valid ${statusCodes} ${duration};"
  ) cacheCfg.valid;

  phpLocationConfig = lib.optionalString cacheCfg.enable (
    lib.concatStringsSep "\n" (
      lib.filter (line: line != "") (
        [
          "fastcgi_cache ${zoneName};"
          ''fastcgi_cache_key "${escapeNginxDoubleQuoted cacheCfg.key}";''
          "fastcgi_cache_bypass ${skipVar};"
          "fastcgi_no_cache ${skipVar};"
        ]
        ++ validLines # Det är måste vi ändra, det är inte "valid" på det sätt som den kommunicerar
        ++ lib.optional (
          cacheCfg.ignoreHeaders != [ ]
        ) "fastcgi_ignore_headers ${lib.concatStringsSep " " cacheCfg.ignoreHeaders};"
        ++ lib.optional (
          cacheCfg.useStale != [ ]
        ) "fastcgi_cache_use_stale ${lib.concatStringsSep " " cacheCfg.useStale};"
        ++ lib.optional cacheCfg.lock "fastcgi_cache_lock on;"
        ++ lib.optional cacheCfg.backgroundUpdate "fastcgi_cache_background_update on;"
      )
    )
    + "\n"
  );

  allowLines = lib.concatMapStringsSep "\n" (cidr: "allow ${cidr};") cacheCfg.purge.allow;
  purgePrefix = cacheCfg.purge.pathPrefix;
  escapedPurgePrefix = escapeNginxDoubleQuoted purgePrefix;

  purgeLocations = lib.optionalAttrs (cacheCfg.enable && cacheCfg.purge.enable) {
    "~ ^${escapedPurgePrefix}/" = {
      extraConfig = ''
        auth_basic off;
        ${allowLines}
        deny all;
        fastcgi_cache_purge ${zoneName} "${escapeNginxDoubleQuoted purgeKeyExpression}";
      '';
    };

    "= ${purgePrefix}-all" = {
      extraConfig = ''
        auth_basic off;
        ${allowLines}
        deny all;
        fastcgi_cache ${zoneName};
        fastcgi_cache_key "${escapeNginxDoubleQuoted cacheCfg.key}";
        fastcgi_cache_purge PURGE purge_all from ${lib.concatStringsSep " " cacheCfg.purge.allow};
      '';
    };
  };
in
{
  inherit
    zoneName
    cachePath
    skipVar
    httpConfig
    serverConfig
    phpLocationConfig
    purgeLocations
    ;
}
