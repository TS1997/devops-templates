{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;

  # Jobs running as root can write to the textfile directory.
  backups = lib.filterAttrs (_: backup: backup.user == "root") config.services.restic.backups;
  checks = lib.filterAttrs (name: _: backups ? ${name}) config.services.ts1997.restic.jobs;

  startFile = name: "/run/restic-backups-${name}/ts1997-start";

  path = lib.makeBinPath [
    pkgs.coreutils
    pkgs.gnused
    pkgs.jq
  ];

  # Writes stdin atomically to the textfile; never fails the unit.
  writeMetrics = file: ''
    tmp=$(mktemp -p ${cfg.textfileDirectory} .${baseNameOf file}.XXXXXX)
    cat > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
  '';

  postStop =
    name: backup:
    let
      file = "${cfg.textfileDirectory}/backup-${name}.prom";
      restic = lib.getExe backup.package;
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

        if [ "$SERVICE_RESULT" = success ]; then
          success=1
          last_success=$now
          if summary=$(${restic} snapshots --json --no-lock \
            --host ${lib.escapeShellArg config.networking.hostName} \
            | jq -er 'length as $n | max_by(.time).summary | "\($n) \(.total_bytes_processed) \(.data_added)"'); then
            read -r snapshots size added <<< "$summary"
          fi
          if total=$(${restic} stats --mode raw-data --json --no-lock | jq -er .total_size); then
            repository=$total
          fi
        fi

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
      ) || echo "Failed to write backup metrics" >&2
    '';

  checkPostStop =
    name:
    let
      file = "${cfg.textfileDirectory}/backup-check-${name}.prom";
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
  config = lib.mkIf (cfg.enable && backups != { }) {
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
      ) checks;
  };
}
