# Per-application series for the application and capacity dashboards (and later alerts).
{
  name = "applications";
  rules = [
    {
      record = "application:cpu_usage_cores:rate5m";
      expr = "sum by (server, application) (rate(container_cpu_usage_seconds_total[5m]))";
    }
    {
      record = "application:memory_working_set_bytes:sum";
      expr = "sum by (server, application) (container_memory_working_set_bytes)";
    }
    {
      record = "application:disk_io_bytes:rate5m";
      expr = "sum by (server, application) (rate(container_blkio_device_usage_total[5m]))";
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
  ];
}
