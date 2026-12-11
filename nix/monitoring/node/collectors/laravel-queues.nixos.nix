{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  file = "${cfg.textfileDirectory}/laravel-queues.prom";

  sites = lib.filterAttrs (
    _: site: site.enable && site.monitoring.enable && site.queue.enable
  ) config.services.ts1997.laravelSites;

  database = site: if site.database.enable then site.database else null;
  redisServers = config.services.ts1997.redis.servers;

  # Jobs per queue and state; database queues also give the age of the oldest pending job.
  jobsSql = {
    mysql = ''
      SELECT queue,
        SUM(reserved_at IS NULL AND available_at <= UNIX_TIMESTAMP()),
        SUM(reserved_at IS NULL AND available_at > UNIX_TIMESTAMP()),
        SUM(reserved_at IS NOT NULL),
        COALESCE(UNIX_TIMESTAMP() - MIN(CASE WHEN reserved_at IS NULL AND available_at <= UNIX_TIMESTAMP() THEN available_at END), 0)
      FROM jobs GROUP BY queue'';
    pgsql = ''
      SELECT queue,
        COUNT(*) FILTER (WHERE reserved_at IS NULL AND available_at <= EXTRACT(EPOCH FROM now())),
        COUNT(*) FILTER (WHERE reserved_at IS NULL AND available_at > EXTRACT(EPOCH FROM now())),
        COUNT(*) FILTER (WHERE reserved_at IS NOT NULL),
        COALESCE(EXTRACT(EPOCH FROM now())::bigint - MIN(available_at) FILTER (WHERE reserved_at IS NULL AND available_at <= EXTRACT(EPOCH FROM now())), 0)
      FROM jobs GROUP BY queue'';
  };

  sql =
    db: query:
    if db.driver == "mysql" then
      "mariadb --batch --skip-column-names ${lib.escapeShellArg db.name} -e ${lib.escapeShellArg query}"
    else
      ''runuser -u postgres -- psql --no-psqlrc -qAt -F "$(printf '\t')" -d ${lib.escapeShellArg db.name} -c ${lib.escapeShellArg query}'';

  measure =
    name: site:
    let
      db = database site;
      app = lib.escapeShellArg name;
    in
    ''
      queue_start ${app}
      ${lib.optionalString (site.queue.connection == "redis" && redisServers ? ${name}) ''
        redis_queues ${app} ${lib.escapeShellArg redisServers.${name}.socket}
      ''}
      ${lib.optionalString (site.queue.connection == "database" && db != null) ''
        ${sql db jobsSql.${db.driver}} | database_queues ${app}
      ''}
      queue_end ${app}
      ${lib.optionalString (db != null) ''
        failed=$(${sql db "SELECT COUNT(*) FROM failed_jobs"}) \
          && echo "ts1997_queue_failed_jobs{application=\"${name}\"} $failed"
      ''}
    '';

  script = pkgs.writeShellScript "ts1997-laravel-queues" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .laravel-queues.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    declare -A jobs

    # Queues without jobs have no keys/rows; report the default queue as 0 instead of nothing.
    queue_start() {
      jobs=()
      local state
      for state in pending delayed reserved; do jobs["default/$state"]=0; done
    }

    queue_end() {
      local key
      for key in "''${!jobs[@]}"; do
        echo "ts1997_queue_jobs{application=\"$1\",queue=\"''${key%/*}\",state=\"''${key#*/}\"} ''${jobs[$key]}"
      done
    }

    # Laravel keys: <prefix>queues:<queue> (list), ...:delayed and ...:reserved (sorted sets).
    redis_queues() {
      local key queue
      while read -r key; do
        queue=''${key##*queues:}
        case "$queue" in
          *:notify) ;;
          *:delayed) jobs["''${queue%:delayed}/delayed"]=$(redis-cli -s "$2" ZCARD "$key") ;;
          *:reserved) jobs["''${queue%:reserved}/reserved"]=$(redis-cli -s "$2" ZCARD "$key") ;;
          *) jobs["$queue/pending"]=$(redis-cli -s "$2" LLEN "$key") ;;
        esac
      done < <(redis-cli -s "$2" --scan --pattern '*queues:*')
    }

    database_queues() {
      local queue pending delayed reserved oldest
      while IFS=$'\t' read -r queue pending delayed reserved oldest; do
        jobs["$queue/pending"]=$pending
        jobs["$queue/delayed"]=$delayed
        jobs["$queue/reserved"]=$reserved
        echo "ts1997_queue_oldest_pending_seconds{application=\"$1\",queue=\"$queue\"} $oldest"
      done
    }

    {
      echo "# HELP ts1997_queue_jobs Laravel queue jobs by state (pending, delayed, reserved)."
      echo "# TYPE ts1997_queue_jobs gauge"
      echo "# HELP ts1997_queue_oldest_pending_seconds Age of the oldest pending job (database queues only)."
      echo "# TYPE ts1997_queue_oldest_pending_seconds gauge"
      echo "# HELP ts1997_queue_failed_jobs Rows in the failed_jobs table."
      echo "# TYPE ts1997_queue_failed_jobs gauge"
      ${lib.concatStrings (lib.mapAttrsToList measure sites)}
      echo "# HELP ts1997_queue_last_success_timestamp_seconds When the queues were last measured."
      echo "# TYPE ts1997_queue_last_success_timestamp_seconds gauge"
      echo "ts1997_queue_last_success_timestamp_seconds $(date +%s)"
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && sites != { }) {
    systemd.services.ts1997-laravel-queues = {
      description = "Measure Laravel queues for monitoring";
      path = [
        pkgs.coreutils
        pkgs.util-linux
        config.services.redis.package
      ]
      ++ lib.optional config.services.mysql.enable config.services.mysql.package
      ++ lib.optional config.services.postgresql.enable config.services.postgresql.package;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = script;
        Nice = 10;
      };
    };

    systemd.timers.ts1997-laravel-queues = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "1min";
      };
    };
  };
}
