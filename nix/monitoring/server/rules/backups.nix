# Backups the hosts expect (collectors/backups): one alert per job, the overdue one winning.
{ anyHostExports, ... }:
let
  nodeExporter = anyHostExports "node";
  deadline = kind: ''ts1997_backup_expected_max_age_seconds{kind="${kind}"}'';
  # Never succeeded counts from enrollment, so a new job gets one interval of grace.
  overdue = kind: lastSuccess: ''
    (
      time() - max by (server, backup) (${lastSuccess})
      or (time() - max by (server, backup) (ts1997_backup_enrolled_timestamp_seconds) unless on (server, backup) ${lastSuccess})
    )
    > on (server, backup) max by (server, backup) (${deadline kind})'';
  runOverdue = overdue "run" "ts1997_backup_last_success_timestamp_seconds";
  checkOverdue = overdue "check" "ts1997_backup_last_check_success_timestamp_seconds";
in
{
  name = "backups";
  rules = {
    BackupOverdue = {
      enable = nodeExporter;
      expr = runOverdue;
      labels.severity = "critical";
      annotations.summary = "Backup {{ $labels.backup }} on {{ $labels.server }} last succeeded {{ $value | humanizeDuration }} ago; check restic-backups-{{ $labels.backup }}.service.";
    };
    BackupFailed = {
      enable = nodeExporter;
      expr = ''
        max by (server, backup) (ts1997_backup_last_run_success) == 0
        and on (server, backup) ${deadline "run"}
        unless on (server, backup) (${runOverdue})'';
      labels.severity = "warning";
      annotations.summary = "The last run of backup {{ $labels.backup }} on {{ $labels.server }} failed; see journalctl -u restic-backups-{{ $labels.backup }}.";
    };
    BackupCheckOverdue = {
      enable = nodeExporter;
      expr = checkOverdue;
      labels.severity = "warning";
      annotations.summary = "The repository check of backup {{ $labels.backup }} on {{ $labels.server }} last succeeded {{ $value | humanizeDuration }} ago.";
    };
    BackupCheckFailed = {
      enable = nodeExporter;
      expr = ''
        max by (server, backup) (ts1997_backup_last_check_success) == 0
        and on (server, backup) ${deadline "check"}
        unless on (server, backup) (${checkOverdue})'';
      labels.severity = "warning";
      annotations.summary = "The last repository check of backup {{ $labels.backup }} on {{ $labels.server }} failed; see journalctl -u restic-check-{{ $labels.backup }}.";
    };
  };
}
