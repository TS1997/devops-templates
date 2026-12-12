{ anyHostExports, ... }:
let
  realFilesystems = ''fstype!~"tmpfs|ramfs"'';
  diskUsedPercent = "100 * (1 - node_filesystem_avail_bytes{${realFilesystems}} / node_filesystem_size_bytes{${realFilesystems}})";
  # The rules on node_exporter series.
  nodeExporter = anyHostExports "node";
  # acme-* fail first when a renewal does; then the template's collectors and the daemons sites need.
  failedUnits = builtins.concatStringsSep "|" [
    "acme-.+"
    "ts1997-.+"
    "restic-(backups|check)-.+"
    "nginx"
    "phpfpm-.+"
    "mysql"
    "postgresql(-setup)?"
    "redis-.+"
    "laravel-.+"
    "alloy"
    "prometheus.*"
    "alertmanager"
    "grafana"
    "loki"
  ];
in
{
  name = "node";
  rules = {
    InstanceDown = {
      enable = nodeExporter;
      expr = ''up{job="node"} == 0'';
      for = "2m";
      labels.severity = "critical";
      annotations.summary = "{{ $labels.server }} is not responding to Prometheus.";
    };
    ExporterDown = {
      expr = ''up{job!~"node|blackbox"} == 0'';
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "The {{ $labels.job }} metrics endpoint on {{ $labels.server }} is not responding.";
    };
    HighCpuUsage = {
      enable = nodeExporter;
      expr = ''100 * (1 - avg by (instance, server) (rate(node_cpu_seconds_total{mode="idle"}[5m]))) > 85'';
      for = "15m";
      labels.severity = "warning";
      annotations.summary = "CPU usage on {{ $labels.server }} is {{ $value | humanize }}%.";
    };
    HighLoad = {
      enable = nodeExporter;
      expr = ''node_load15 / count without (cpu, mode) (node_cpu_seconds_total{mode="idle"}) > 1.5'';
      for = "15m";
      labels.severity = "info";
      annotations.summary = "15 min load per core on {{ $labels.server }} is {{ $value | humanize }}.";
    };
    LowMemory = {
      enable = nodeExporter;
      expr = "100 * node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes < 10";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "Only {{ $value | humanize }}% memory available on {{ $labels.server }}.";
    };
    DiskAlmostFull = {
      enable = nodeExporter;
      expr = "${diskUsedPercent} > 85";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "{{ $labels.mountpoint }} on {{ $labels.server }} is {{ $value | humanize }}% full.";
    };
    DiskFillingUp = {
      enable = nodeExporter;
      expr = "predict_linear(node_filesystem_avail_bytes{${realFilesystems}}[6h], 24 * 3600) < 0 and ${diskUsedPercent} > 70";
      for = "30m";
      labels.severity = "warning";
      annotations.summary = "{{ $labels.mountpoint }} on {{ $labels.server }} is predicted to be full within 24 hours.";
    };
    UnitFailed = {
      enable = nodeExporter;
      # Services worth acting on; backups the hosts expect are reported by the backup rules instead.
      expr = ''
        node_systemd_unit_state{state="failed", name=~"(${failedUnits})\\.service"} == 1
        unless on (server, name) label_replace(ts1997_backup_expected_max_age_seconds{kind="run"}, "name", "restic-backups-$1.service", "backup", "(.+)")
        unless on (server, name) label_replace(ts1997_backup_expected_max_age_seconds{kind="check"}, "name", "restic-check-$1.service", "backup", "(.+)")'';
      for = "5m";
      labels.severity = "warning";
      annotations.summary = "{{ $labels.name }} on {{ $labels.server }} has failed; see journalctl -u {{ $labels.name }}.";
    };
  };
}
