{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  file = "${cfg.textfileDirectory}/laravel-queues.prom";

  # Enabled Laravel sites with queue monitoring.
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

  # SQL queries for counting jobs per queue and state, and for getting the age of the oldest pending job.
  sql =
    db: query:
    if db.driver == "mysql" then
      "mariadb --batch --skip-column-names ${lib.escapeShellArg db.name} -e ${lib.escapeShellArg query}"
    else
      ''runuser -u postgres -- psql --no-psqlrc -qAt -F "$(printf '\t')" -d ${lib.escapeShellArg db.name} -c ${lib.escapeShellArg query}'';

  # Escape a string for use as a label in Prometheus metrics.
  escapeLabel = lib.replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ];

  # Measure the queue status for a given Laravel site.
  measure =
    name: site:
    let
      db = database site;
      reader =
        if site.queue.connection == "redis" && redisServers ? ${name} then
          "redis_queues ${lib.escapeShellArg redisServers.${name}.socket}"
        else if site.queue.connection == "database" && db != null then
          ''rows=$(${sql db jobsSql.${db.driver}}) && database_queues "$rows"''
        else
          null;
    in
    ''
      app=${lib.escapeShellArg (escapeLabel name)}
      ${
        if reader == null then
          ''status_lines+=("ts1997_queue_collection_status{application=\"$app\",status=\"unsupported\"} 1")''
        else
          ''
            jobs=()
            app_oldest=()
            if ${reader}; then commit_app; else fail_app "queues"; fi
          ''
      }
      ${lib.optionalString (db != null) ''
        if failed=$(${sql db "SELECT COUNT(*) FROM failed_jobs"}) && is_count "$failed"; then
          failed_lines+=("ts1997_queue_failed_jobs{application=\"$app\"} $failed")
        else
          fail_app "failed_jobs"
        fi
      ''}
    '';

  script = pkgs.writeShellScript "ts1997-laravel-queues" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .laravel-queues.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    declare -A jobs
    app_oldest=()
    jobs_lines=()
    oldest_lines=()
    failed_lines=()
    status_lines=()
    complete=1

    is_count() { [[ $1 =~ ^[0-9]+(\.[0-9]+)?$ ]]; }

    label() {
      local s=''${1//\\/\\\\}
      s=''${s//\"/\\\"}
      printf '%s' "''${s//$'\n'/\\n}"
    }

    # Only a complete read is published, so a failure never looks like an idle queue.
    commit_app() {
      local key state
      # Queues without jobs have no keys/rows; report the default queue as 0 instead of nothing.
      for state in pending delayed reserved; do
        [[ -v jobs["default/$state"] ]] || jobs["default/$state"]=0
      done
      for key in "''${!jobs[@]}"; do
        jobs_lines+=("ts1997_queue_jobs{application=\"$app\",queue=\"$(label "''${key%/*}")\",state=\"''${key##*/}\"} ''${jobs[$key]}")
      done
      oldest_lines+=("''${app_oldest[@]}")
      status_lines+=("ts1997_queue_collection_status{application=\"$app\",status=\"ok\"} 1")
    }

    fail_app() {
      echo "$app: reading $1 failed" >&2
      [[ $1 == queues ]] && status_lines+=("ts1997_queue_collection_status{application=\"$app\",status=\"failed\"} 1")
      complete=0
    }

    # Laravel keys: <prefix>queues:<queue> (list), ...:delayed and ...:reserved (sorted sets).
    redis_queues() {
      local keys key queue n
      keys=$(redis-cli -s "$1" --scan --pattern '*queues:*') || return 1
      while read -r key; do
        [[ -n $key ]] || continue
        queue=''${key##*queues:}
        case "$queue" in
          *:notify) continue ;;
          *:delayed) n=$(redis-cli -s "$1" ZCARD "$key") && queue="''${queue%:delayed}/delayed" ;;
          *:reserved) n=$(redis-cli -s "$1" ZCARD "$key") && queue="''${queue%:reserved}/reserved" ;;
          *) n=$(redis-cli -s "$1" LLEN "$key") && queue="$queue/pending" ;;
        esac || return 1
        is_count "$n" || return 1
        jobs["$queue"]=$n
      done <<<"$keys"
    }

    database_queues() {
      local queue pending delayed reserved oldest
      while IFS=$'\t' read -r queue pending delayed reserved oldest; do
        [[ -n $queue ]] || continue
        is_count "$pending" && is_count "$delayed" && is_count "$reserved" && is_count "$oldest" || return 1
        jobs["$queue/pending"]=$pending
        jobs["$queue/delayed"]=$delayed
        jobs["$queue/reserved"]=$reserved
        app_oldest+=("ts1997_queue_oldest_pending_seconds{application=\"$app\",queue=\"$(label "$queue")\"} $oldest")
      done <<<"$1"
    }

    family() {
      echo "# HELP $1 $2"
      echo "# TYPE $1 gauge"
      shift 2
      (($#)) && printf '%s\n' "$@"
    }

    ${lib.concatStrings (lib.mapAttrsToList measure sites)}

    last_success=$(date +%s)
    if ((!complete)); then
      last_success=$(sed -n 's/^ts1997_queue_last_success_timestamp_seconds //p' ${file} 2>/dev/null)
    fi

    {
      family ts1997_queue_jobs "Laravel queue jobs by state (pending, delayed, reserved)." "''${jobs_lines[@]}"
      family ts1997_queue_oldest_pending_seconds "Age of the oldest pending job (database queues only)." "''${oldest_lines[@]}"
      family ts1997_queue_failed_jobs "Rows in the failed_jobs table." "''${failed_lines[@]}"
      family ts1997_queue_collection_status "Whether each application's queues were read (ok, failed or unsupported)." "''${status_lines[@]}"
      if [[ -n $last_success ]]; then
        family ts1997_queue_last_success_timestamp_seconds "When all queues were last read completely." \
          "ts1997_queue_last_success_timestamp_seconds $last_success"
      fi
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
    ((complete))
  '';
in
{
  config = lib.mkIf (cfg.enable && sites != { }) {
    systemd.services.ts1997-laravel-queues = {
      description = "Measure Laravel queues for monitoring";
      # Wait for databases restarted in the same switch; the timer fires immediately when added.
      after = [
        "postgresql.service"
        "postgresql.target"
        "mysql.service"
      ]
      ++ map (name: "redis-${name}.service") (lib.attrNames redisServers);
      path =
        with pkgs;
        [
          coreutils
          util-linux
        ]
        ++ lib.optional config.services.ts1997.redis.enable config.services.redis.package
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
