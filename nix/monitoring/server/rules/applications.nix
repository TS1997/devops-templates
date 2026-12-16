# Application symptoms the HTTPS check of one path doesn't see.
{ anyHostExports, ... }:
let
  production = ''{{ if eq $labels.environment "production" }}'';
  # Adds the inventory's environment; series of unknown applications drop out.
  withEnvironment = expr: ''
    (${expr})
    * on (server, application) group_left (environment) max by (server, application, environment) (ts1997_application_info)'';
in
{
  name = "applications";
  rules = {
    HighServerErrorRate = {
      enable = anyHostExports "nginxlog";
      # At least 20 requests in 15m, so a single failing request on a quiet site doesn't count.
      expr = withEnvironment ''
        sum by (server, application) (increase(nginx_vhost_http_response_count_total{status=~"5.."}[15m]))
        / (sum by (server, application) (increase(nginx_vhost_http_response_count_total[15m])) >= 20)
        > 0.05'';
      for = "5m";
      labels.severity = "${production}warning{{ else }}info{{ end }}";
      annotations.summary = "{{ $value | humanizePercentage }} of the requests to {{ $labels.application }} on {{ $labels.server }} failed with a 5xx in the last 15 minutes.";
    };
    QueueBacklog = {
      enable = anyHostExports "node";
      # Database queues only; Redis queues have no age.
      expr = withEnvironment "max by (server, application) (ts1997_queue_oldest_pending_seconds) > 1800";
      for = "5m";
      labels.severity = "${production}warning{{ else }}info{{ end }}";
      annotations.summary = "The oldest queued job of {{ $labels.application }} on {{ $labels.server }} has waited {{ $value | humanizeDuration }}.";
    };
    ApplicationErrors = {
      enable = anyHostExports "alloy";
      # Error lines of the application's logs, services and browsers; nginx's own are HighServerErrorRate's.
      expr = ''
        sum by (server, application, environment, component) (increase(ts1997_log_errors_total{application!="", component!="nginx"}[15m]))
        > 5'';
      labels.severity = "${production}warning{{ else }}info{{ end }}";
      annotations.summary = "{{ $labels.application }} on {{ $labels.server }} logged {{ $value | humanize }} errors ({{ $labels.component }}) in the last 15 minutes.";
    };
  };
}
