# HTTPS checks of the applications from the monitoring server. Grafana's own check is GrafanaDown.
{ anyProbedApplication, ... }:
let
  production = ''{{ if eq $labels.environment "production" }}'';
in
{
  name = "probes";
  rules = {
    SiteDown = {
      enable = anyProbedApplication;
      # The last result within 30m, so a check that stops reporting isn't taken for a recovery.
      expr = ''last_over_time(probe_success{job="blackbox", framework!="grafana"}[30m]) == 0'';
      for = "5m";
      labels.severity = "${production}critical{{ else }}info{{ end }}";
      annotations.summary = "{{ $labels.application }} on {{ $labels.server }} failed its HTTPS check ({{ $labels.instance }}).";
    };
    SiteUnobserved = {
      # Per target; a down blackbox exporter is reported once, by ExporterDown.
      expr = ''
        (
          up{job="blackbox"} == 0
          or (up{job="blackbox"} == 1 unless on (instance) probe_success{job="blackbox"})
        )
        unless on () (up{job="blackbox-exporter"} == 0)'';
      for = "5m";
      labels.severity = "${production}warning{{ else }}info{{ end }}";
      annotations.summary = "The HTTPS check of {{ $labels.application }} on {{ $labels.server }} ({{ $labels.instance }}) returns no result.";
    };
    CertificateRenewalOverdue = {
      # Grace: the ACME timer's 24h jitter plus 3 days. The value is the remaining validity.
      expr = ''
        (probe_ssl_earliest_cert_expiry{job="blackbox"} - time())
        and on (server, application, instance)
        (time() - application:tls_renewal_due:timestamp_seconds > 4 * 86400)'';
      labels.severity = "${production}{{ if lt $value 604800.0 }}critical{{ else }}warning{{ end }}{{ else }}info{{ end }}";
      annotations.summary = "The certificate of {{ $labels.instance }} ({{ $labels.application }} on {{ $labels.server }}) was not renewed on schedule and expires in {{ $value | humanizeDuration }}.";
    };
  };
}
