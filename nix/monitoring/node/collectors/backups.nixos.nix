{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  restic = config.services.ts1997.restic;
  dir = cfg.textfileDirectory;

  # Jobs running as root can write to the textfile directory.
  backups = lib.filterAttrs (_: backup: backup.user == "root") config.services.restic.backups;
  checks = lib.filterAttrs (name: _: backups ? ${name}) restic.jobs;
  uncovered = lib.attrNames (
    lib.filterAttrs (_: backup: backup.user != "root") config.services.restic.backups
  );

  startFile = name: "/run/restic-backups-${name}/ts1997-start";
  hours = n: n * 3600;

  # Determine the schedule for daily checks.
  dailySchedule =
    timer:
    timer != null
    && lib.elem (timer.OnCalendar or "") [
      "daily"
      "03:30"
    ]
    && lib.elem (toString (timer.RandomizedDelaySec or "0")) [
      "0"
      "1h"
    ];

  # Determine the schedule for weekly checks.
  weeklyCheckSchedule =
    restic.check.timerConfig == {
      OnCalendar = "Sun 13:00";
      RandomizedDelaySec = "1h";
      Persistent = "true";
    };

  # Max seconds since a backup's last success: explicit maxAgeHours, else a day plus slack for the default timer.
  runDeadline =
    name: backup:
    if (restic.jobs.${name}.maxAgeHours or null) != null then
      hours restic.jobs.${name}.maxAgeHours
    else if dailySchedule backup.timerConfig then
      hours 26
    else
      null;

  # Same for checks, shared by all jobs: explicit maxAgeHours, else a week plus a day for the default timer.
  checkDeadline =
    if restic.check.maxAgeHours != null then
      hours restic.check.maxAgeHours
    else if weeklyCheckSchedule then
      hours (8 * 24)
    else
      null;

  # Backups with a known deadline, by job name.
  runDeadlines = lib.filterAttrs (_: deadline: deadline != null) (lib.mapAttrs runDeadline backups);

  # Checks with a known deadline, by job name.
  checkDeadlines = lib.optionalAttrs (checkDeadline != null) (
    lib.mapAttrs (_: _: checkDeadline) checks
  );

  # Custom-scheduled jobs that can't be expected without maxAgeHours; reported as warnings.
  noDeadline =
    lib.attrNames (lib.filterAttrs (name: _: !(runDeadlines ? ${name})) backups)
    ++ lib.optionals (checkDeadline == null) (map (name: "check-${name}") (lib.attrNames checks));

  path = lib.makeBinPath [
    pkgs.coreutils
    pkgs.gnused
    pkgs.jq
  ];

  # Writes stdin atomically to the textfile; never fails the unit.
  writeMetrics = file: ''
    tmp=$(mktemp -p ${dir} .${baseNameOf file}.XXXXXX)
    cat > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
  '';

  # Which jobs must report, by when, and since when (kept across rebuilds, so new jobs get a grace period).
  expectedFile = "${dir}/backups-expected.prom";
  resultFiles =
    map (name: "backup-${name}.prom") (lib.attrNames backups)
    ++ map (name: "backup-check-${name}.prom") (lib.attrNames checks);
  expectedScript = pkgs.writeShellScript "ts1997-backup-expected" ''
    set -uo pipefail
    export PATH=${path}:$PATH
    now=$(date +%s)
    enrolled() {
      local since
      since=$(sed -n "s/^ts1997_backup_enrolled_timestamp_seconds{backup=\"$1\"} //p" ${expectedFile} 2>/dev/null)
      echo "ts1997_backup_enrolled_timestamp_seconds{backup=\"$1\"} ''${since:-$now}"
    }
    {
      echo "# HELP ts1997_backup_expected_max_age_seconds Expected backup jobs (kind run or check) and how old their last success may be."
      echo "# TYPE ts1997_backup_expected_max_age_seconds gauge"
      ${lib.concatStrings (
        lib.mapAttrsToList (name: deadline: ''
          echo 'ts1997_backup_expected_max_age_seconds{backup="${name}",kind="run"} ${toString deadline}'
        '') runDeadlines
        ++ lib.mapAttrsToList (name: deadline: ''
          echo 'ts1997_backup_expected_max_age_seconds{backup="${name}",kind="check"} ${toString deadline}'
        '') checkDeadlines
      )}
      echo "# HELP ts1997_backup_enrolled_timestamp_seconds When the job was first expected on this host."
      echo "# TYPE ts1997_backup_enrolled_timestamp_seconds gauge"
      ${lib.concatMapStrings (name: ''
        enrolled ${lib.escapeShellArg name}
      '') (lib.attrNames (runDeadlines // checkDeadlines))}
    } | { ${writeMetrics expectedFile} }

    # Results of removed jobs (only files written by this collector).
    keep=(${lib.escapeShellArgs resultFiles})
    for f in ${dir}/backup-*.prom; do
      [[ -e $f ]] || continue
      [[ " ''${keep[*]} " == *" $(basename "$f") "* ]] || rm -f "$f"
    done
  '';

  # Post-stop hook for backup jobs: records the last run and repository statistics.
  postStop =
    name: backup:
    let
      file = "${dir}/backup-${name}.prom";
      resticBin = lib.getExe backup.package;
    in
    ''
      (
        set -u
        export PATH=${path}:$PATH
        prev() { sed -n "s/^ts1997_backup_$1{[^}]*} //p" ${file} 2>/dev/null; }
        labels='backup="${name}",application="${name}"'

        now=$(date +%s)
        start=$(cat ${startFile name} 2>/dev/null || echo "$now")
        success=0
        last_success=$(prev last_success_timestamp_seconds)
        size=$(prev last_snapshot_size_bytes)
        added=$(prev last_snapshot_added_bytes)
        snapshots=$(prev snapshots)
        repository=$(prev repository_size_bytes)

        publish() {
          {
            echo "ts1997_backup_last_run_timestamp_seconds{$labels} $now"
            echo "ts1997_backup_last_run_success{$labels} $success"
            echo "ts1997_backup_last_duration_seconds{$labels} $((now - start))"
            [ -n "$last_success" ] && echo "ts1997_backup_last_success_timestamp_seconds{$labels} $last_success"
            [ -n "$size" ] && echo "ts1997_backup_last_snapshot_size_bytes{$labels} $size"
            [ -n "$added" ] && echo "ts1997_backup_last_snapshot_added_bytes{$labels} $added"
            [ -n "$snapshots" ] && echo "ts1997_backup_snapshots{$labels} $snapshots"
            [ -n "$repository" ] && echo "ts1997_backup_repository_size_bytes{$labels} $repository"
          } | { ${writeMetrics file} }
        }

        if [ "$SERVICE_RESULT" = success ]; then
          success=1
          last_success=$now
        fi
        # The result first; the repository statistics are optional and bounded.
        publish
        if [ $success = 1 ]; then
          if summary=$(timeout 30 ${resticBin} snapshots --json --no-lock \
            --host ${lib.escapeShellArg config.networking.hostName} \
            | jq -er 'length as $n | max_by(.time).summary | "\($n) \(.total_bytes_processed) \(.data_added)"'); then
            read -r snapshots size added <<< "$summary"
          fi
          if total=$(timeout 30 ${resticBin} stats --mode raw-data --json --no-lock | jq -er .total_size); then
            repository=$total
          fi
          publish
        fi
      ) || echo "Failed to write backup metrics" >&2
    '';

  # Post-stop hook for backup checks: records the last check timestamp and success.
  checkPostStop =
    name:
    let
      file = "${dir}/backup-check-${name}.prom";
    in
    ''
      (
        set -u
        export PATH=${path}:$PATH
        labels='backup="${name}",application="${name}"'
        last_success=$(sed -n "s/^ts1997_backup_last_check_success_timestamp_seconds{[^}]*} //p" ${file} 2>/dev/null)
        success=0
        if [ "$SERVICE_RESULT" = success ]; then
          success=1
          last_success=$(date +%s)
        fi
        {
          echo "ts1997_backup_last_check_timestamp_seconds{$labels} $(date +%s)"
          echo "ts1997_backup_last_check_success{$labels} $success"
          [ -n "$last_success" ] && echo "ts1997_backup_last_check_success_timestamp_seconds{$labels} $last_success"
        } | { ${writeMetrics file} }
      ) || echo "Failed to write backup check metrics" >&2
    '';
in
{
  config = lib.mkIf cfg.enable {
    warnings =
      map (
        name:
        "services.ts1997.monitoring.node: restic backup ${name} runs as a non-root user and isn't monitored."
      ) uncovered
      ++ map (
        name:
        "services.ts1997.monitoring.node: restic ${name} has a custom schedule and no deadline, so it isn't expected; set services.ts1997.restic.${
          if lib.hasPrefix "check-" name then "check" else "jobs.${name}"
        }.maxAgeHours."
      ) noDeadline;

    systemd.services =
      lib.mapAttrs' (
        name: backup:
        lib.nameValuePair "restic-backups-${name}" {
          preStart = lib.mkBefore ''
            date +%s > ${startFile name}
          '';
          postStop = lib.mkAfter (postStop name backup);
        }
      ) backups
      // lib.mapAttrs' (
        name: _: lib.nameValuePair "restic-check-${name}" { postStop = checkPostStop name; }
      ) checks
      // {
        ts1997-backup-expected = {
          description = "Record which backups monitoring expects";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = expectedScript;
          };
        };
      };
  };
}
