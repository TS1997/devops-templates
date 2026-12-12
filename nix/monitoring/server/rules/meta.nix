# The monitoring stack itself.
{ ... }:
{
  name = "meta";
  rules = {
    PrometheusRuleFailures = {
      expr = "increase(prometheus_rule_evaluation_failures_total[15m]) > 0";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to evaluate rules in {{ $labels.rule_group }}.";
    };
    PrometheusConfigReloadFailed = {
      expr = "prometheus_config_last_reload_successful == 0";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to reload its configuration.";
    };
    PrometheusTSDBCompactionsFailing = {
      expr = "increase(prometheus_tsdb_compactions_failed_total[6h]) > 0";
      labels.severity = "warning";
      annotations.summary = "Prometheus on {{ $labels.server }} failed to compact its database.";
    };
    AlertmanagerNotificationsFailing = {
      # Holds 20m past a failure, so a one-off rejected notification still gets noticed.
      expr = "sum by (server, integration) (increase(alertmanager_notifications_failed_total[20m])) > 0";
      labels.severity = "critical";
      annotations.summary = "Alertmanager on {{ $labels.server }} failed to send {{ $labels.integration }} notifications.";
    };
    AlertmanagerConfigReloadFailed = {
      expr = "alertmanager_config_last_reload_successful == 0";
      for = "10m";
      labels.severity = "warning";
      annotations.summary = "Alertmanager on {{ $labels.server }} failed to reload its configuration.";
    };
    GrafanaDown = {
      expr = ''probe_success{job="blackbox", framework="grafana"} == 0'';
      for = "5m";
      labels.severity = "warning";
      annotations.summary = "Grafana ({{ $labels.instance }}) is not reachable.";
    };
  };
}
