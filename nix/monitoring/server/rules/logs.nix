# Log entries lost after Alloy read them. Entries never read are not counted here.
{ anyHostExports, logsServer, ... }:
{
  name = "logs";
  rules = {
    LogsDropped = {
      enable = anyHostExports "alloy";
      # Counted only after Alloy has given up retrying, including entries Loki rejected.
      expr = "sum by (server, reason) (increase(loki_write_dropped_entries_total[15m])) > 0";
      labels.severity = "warning";
      annotations.summary = "Alloy on {{ $labels.server }} dropped log entries ({{ $labels.reason }}).";
    };
    LogsDiscarded = {
      enable = logsServer;
      # A rejected push is already reported by the sender as LogsDropped.
      expr = ''
        sum by (server, reason) (increase(loki_discarded_samples_total[15m])) > 0
        unless on () (sum(increase(loki_write_dropped_entries_total[15m])) > 0)'';
      for = "2m";
      labels.severity = "warning";
      annotations.summary = "Loki on {{ $labels.server }} discarded log entries ({{ $labels.reason }}).";
    };
  };
}
