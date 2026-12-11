# Units a site's PHP services (scheduler, queue workers, SSR) need running: they're added to `wants`
# and `after`, so a run that starts while e.g. MySQL restarts during a deploy waits instead of failing.
{
  lib,
  name,
  siteCfg,
}:
[ "phpfpm-${name}.service" ]
++ lib.optional siteCfg.database.enable (
  if siteCfg.database.driver == "pgsql" then "postgresql.service" else "mysql.service"
)
++ lib.optional siteCfg.redis.enable "redis-${name}.service"
