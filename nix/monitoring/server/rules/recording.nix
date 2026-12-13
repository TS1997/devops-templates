# Per-application series for the application and server dashboards (and later alerts).
# container_* series without `name` are the slice totals; with `name` they are one of its services.
{
  name = "applications";
  rules = [
    {
      record = "application:cpu_usage_cores:rate5m";
      expr = ''sum by (server, application) (rate(container_cpu_usage_seconds_total{name=""}[5m]))'';
    }
    {
      record = "application:memory_working_set_bytes:sum";
      expr = ''sum by (server, application) (container_memory_working_set_bytes{name=""})'';
    }
    {
      record = "application:disk_io_bytes:rate5m";
      expr = ''sum by (server, application) (rate(container_blkio_device_usage_total{name=""}[5m]))'';
    }
    {
      record = "application:processes:sum";
      expr = ''sum by (server, application) (container_processes{name!=""})'';
    }
    {
      record = "application:http_requests:rate5m";
      expr = "sum by (server, application) (rate(nginx_vhost_http_response_count_total[5m]))";
    }
    {
      record = "application:http_requests_5xx:rate5m";
      expr = ''sum by (server, application) (rate(nginx_vhost_http_response_count_total{status=~"5.."}[5m]))'';
    }
    {
      record = "application:http_response_time_seconds:p95_5m";
      expr = "histogram_quantile(0.95, sum by (server, application, le) (rate(nginx_vhost_http_response_time_seconds_hist_bucket[5m])))";
    }
    # (satisfied + tolerated / 2) / all requests; 5xx never count as satisfied or tolerated.
    {
      record = "application:apdex:ratio_rate5m";
      expr =
        let
          within =
            limit:
            ''sum by (server, application) (rate(nginx_vhost_http_response_time_seconds_hist_bucket{status!~"5.."}[5m]) and on (server, application, le) label_replace(ts1997_application_apdex_info, "le", "$1", "${limit}", "(.+)"))'';
        in
        "(${within "satisfied"} + ${within "tolerated"}) / 2 / (sum by (server, application) (rate(nginx_vhost_http_response_count_total[5m])) > 0)";
    }
    {
      record = "server:cpu_usage_cores:rate5m";
      expr = ''sum by (server) (rate(node_cpu_seconds_total{mode!~"idle|iowait|steal"}[5m]))'';
    }
    {
      record = "server:memory_used_bytes";
      expr = "max by (server) (node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes)";
    }
    # Cheap inputs for the 7-day capacity figures.
    {
      record = "server:cpu_usage:ratio_rate5m";
      expr = ''server:cpu_usage_cores:rate5m / count by (server) (node_cpu_seconds_total{mode="idle"})'';
    }
    {
      record = "server:memory_used:ratio";
      expr = "server:memory_used_bytes / max by (server) (node_memory_MemTotal_bytes)";
    }
    # When the host's ACME should have renewed the certificate the check sees (collectors/certificates);
    # only while the check sees this host's current or previous certificate, not a CDN's.
    {
      record = "application:tls_renewal_due:timestamp_seconds";
      expr = ''
        (probe_ssl_earliest_cert_expiry{job="blackbox"} - on (server, application) group_left max by (server, application) (ts1997_tls_renewal_lead_seconds))
        and on (server, application, instance)
        (probe_ssl_last_chain_info{job="blackbox"} and on (server, application, fingerprint_sha256) ts1997_tls_host_certificate_info)'';
    }
  ];
}
