# Shared services a scrape can't show as down: the exporter answers while its database doesn't.
{ anyHostExports, ... }:
{
  name = "services";
  rules = {
    MySQLDown = {
      enable = anyHostExports "mysqld";
      expr = "mysql_up == 0";
      for = "2m";
      labels.severity = "critical";
      annotations.summary = "MySQL on {{ $labels.server }} is not answering.";
    };
    PostgreSQLDown = {
      enable = anyHostExports "postgres";
      expr = "pg_up == 0";
      for = "2m";
      labels.severity = "critical";
      annotations.summary = "PostgreSQL on {{ $labels.server }} is not answering.";
    };
    RedisDown = {
      enable = anyHostExports "redis";
      expr = "redis_up == 0";
      for = "2m";
      labels.severity = "critical";
      annotations.summary = "Redis on {{ $labels.server }} is not answering.";
    };
  };
}
