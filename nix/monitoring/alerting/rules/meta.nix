# The monitoring stack itself.
{
  name = "meta";
  rules = [
    {
      # Always firing; routed to the dead man's switch so a dead monitoring server gets noticed.
      alert = "Watchdog";
      expr = "vector(1)";
      labels.severity = "none";
      annotations.summary = "Alerting pipeline is working.";
    }
    {
      alert = "PrometheusRuleFailures";
      expr = "increase(prometheus_rule_evaluation_failures_total[15m]) > 0";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to evaluate rules in {{ $labels.rule_group }}.";
    }
    {
      alert = "PrometheusConfigReloadFailed";
      expr = "prometheus_config_last_reload_successful == 0";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to reload its configuration.";
    }
    {
      alert = "PrometheusTSDBCompactionsFailing";
      expr = "increase(prometheus_tsdb_compactions_failed_total[6h]) > 0";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to compact its database.";
    }
    {
      alert = "AlertmanagerNotificationsFailing";
      expr = "rate(alertmanager_notifications_failed_total[5m]) > 0";
      for = "10m";
      labels.severity = "critical";
      annotations.summary = "Alertmanager on {{ $labels.server }} fails to send {{ $labels.integration }} notifications.";
    }
    {
      alert = "AlertmanagerConfigReloadFailed";
      expr = "alertmanager_config_last_reload_successful == 0";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "Alertmanager on {{ $labels.server }} failed to reload its configuration.";
    }
    {
      alert = "GrafanaDown";
      expr = ''probe_success{job="blackbox", framework="grafana"} == 0'';
      for = "5m";
      labels.severity = "warning";
      annotations.summary = "Grafana ({{ $labels.instance }}) is not reachable.";
    }
  ];
}
