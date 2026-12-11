{
  config,
  lib,
  util,
  ...
}:
let
  ts1997 = config.services.ts1997;
  inSlice = name: { serviceConfig.Slice = lib.mkForce (util.appSlice name); };
in
{
  # Units are named after the site (pool, redis server and backup job names are the site name),
  # so per-site CPU/memory can be read from the slice cgroups. All PHP-FPM pools, so e.g. Matomo's too.
  config.systemd.services = lib.mkMerge [
    (lib.mapAttrs' (
      name: _: lib.nameValuePair "phpfpm-${name}" (inSlice name)
    ) config.services.phpfpm.pools)
    (lib.mapAttrs' (name: _: lib.nameValuePair "redis-${name}" (inSlice name)) (
      lib.optionalAttrs ts1997.redis.enable (
        lib.filterAttrs (name: server: name != "" && server.enable) ts1997.redis.servers
      )
    ))
    (lib.mapAttrs' (
      name: _: lib.nameValuePair "restic-backups-${name}" (inSlice name)
    ) ts1997.restic.jobs)
    (lib.mapAttrs' (
      name: _: lib.nameValuePair "restic-check-${name}" (inSlice name)
    ) ts1997.restic.jobs)
  ];
}
