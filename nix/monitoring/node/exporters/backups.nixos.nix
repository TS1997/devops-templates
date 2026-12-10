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

  startFile = name: "/run/restic-backups-${name}/ts1997-start";

  postStop =
    name: backup:
    let
      file = "${cfg.textfileDirectory}/backup-${name}.prom";
    in
    ''
      (
        set -u
        export PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            pkgs.gnused
            pkgs.jq
          ]
        }:$PATH
        prev() { sed -n "s/^ts1997_backup_$1{[^}]*} //p" ${file} 2>/dev/null; }
        labels='backup="${name}",application="${name}"'

        now=$(date +%s)
        start=$(cat ${startFile name} 2>/dev/null || echo "$now")
        success=0
        last_success=$(prev last_success_timestamp_seconds)
        size=$(prev last_snapshot_size_bytes)
        added=$(prev last_snapshot_added_bytes)

        if [ "$SERVICE_RESULT" = success ]; then
          success=1
          last_success=$now
          if summary=$(${lib.getExe backup.package} snapshots --latest 1 --json --no-lock \
            --host ${lib.escapeShellArg config.networking.hostName} \
            | jq -er 'max_by(.time).summary | "\(.total_bytes_processed) \(.data_added)"'); then
            read -r size added <<< "$summary"
          fi
        fi

        tmp=$(mktemp -p ${cfg.textfileDirectory} .backup-${name}.XXXXXX)
        {
          echo "ts1997_backup_last_run_timestamp_seconds{$labels} $now"
          echo "ts1997_backup_last_run_success{$labels} $success"
          echo "ts1997_backup_last_duration_seconds{$labels} $((now - start))"
          [ -n "$last_success" ] && echo "ts1997_backup_last_success_timestamp_seconds{$labels} $last_success"
          [ -n "$size" ] && echo "ts1997_backup_last_snapshot_size_bytes{$labels} $size"
          [ -n "$added" ] && echo "ts1997_backup_last_snapshot_added_bytes{$labels} $added"
        } > "$tmp"
        chmod 0644 "$tmp"
        mv "$tmp" ${file}
      ) || echo "Failed to write backup metrics" >&2
    '';
in
{
  config = lib.mkIf (cfg.enable && backups != { }) {
    systemd.services = lib.mapAttrs' (
      name: backup:
      lib.nameValuePair "restic-backups-${name}" {
        preStart = lib.mkBefore ''
          date +%s > ${startFile name}
        '';
        postStop = lib.mkAfter (postStop name backup);
      }
    ) backups;
  };
}
