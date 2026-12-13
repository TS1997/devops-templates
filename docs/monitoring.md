# Monitoring

The NixOS modules under [nix/monitoring](../nix/monitoring) give a fleet of servers one central monitoring server:

| Part                                              | Runs on              | What it does                                                                                                                                                |
| ------------------------------------------------- | -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| node role (`services.ts1997.monitoring.node`)     | every monitored host | Exporters for the host and its services, collectors for queues, disk usage, backups and certificates, and (optionally) Alloy shipping logs.                 |
| server role (`services.ts1997.monitoring.server`) | the monitoring host  | Prometheus (scrapes every host, checks every site over HTTPS with blackbox), Alertmanager (Slack/Discord), Grafana (dashboards) and optionally Loki (logs). |

## Setting it up

### On every host

```nix
services.ts1997.monitoring.node = {
  enable = true;
  allowFrom = [ "203.0.113.10" ];  # the monitoring server: scrapes the exporters, its checks skip basic auth
  logs = {
    enable = true;
    url = "https://monitoring.example.com/loki/api/v1/push";
    passwordFile = config.age.secrets.loki-push-password.path;
  };
};
```

- The exporters listen on all interfaces; only iptables rules generated from `allowFrom` (IPv4 or IPv6) keep them private. The host therefore needs `networking.firewall.enable` and **not** `networking.nftables.enable`.
- Requests from `probeFrom` skip basic auth on the available app services, so the HTTPS checks see the real status code. It defaults to `allowFrom`; set it only when the checks come from another address, or to `[ ]` to turn the bypass off (checks of sites behind basic auth then get a 401).
- Enable the node role on the monitoring server too; its own disks and services are only watched that way.

### On the monitoring server

```nix
services.ts1997.monitoring = {
  server = {
    enable = true;
    domain = "monitoring.example.com";   # Grafana, behind nginx with ACME
    hosts = inputs.devops-templates.lib.monitoring.hostsFrom {
      inherit nodes;                                # { <name> = { ip = "..."; }; }
      configurations = inputs.self.nixosConfigurations;
    };
    grafana = {
      adminPasswordFile = config.age.secrets.grafana-admin-password.path;
      secretKeyFile = config.age.secrets.grafana-secret-key.path;
    };
    logs = {
      enable = true;
      passwordFile = config.age.secrets.loki-push-password.path;  # same secret as the hosts'
    };
  };
  alerting.receiver.slack.webhookFile = config.age.secrets.slack-webhook.path; # For sending alerts to Slack
};
```

`lib.monitoring.hostsFrom` reads each host's exporters and applications from its NixOS configuration, so adding an exporter or a site on a host needs no change on the server, just a rebuild of both. Nodes without a configuration are skipped with a warning, as are nodes whose `networking.hostName` differs from their key (metrics use the key as `server`, logs the host name). `hosts.<name>.labels` adds labels to everything scraped from a host.

Other server options:

| Option           | Default |                                                                                                                                                           |
| ---------------- | ------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `retentionTime`  | `1y`    | How long Prometheus keeps metrics.                                                                                                                        |
| `retentionSize`  | none    | E.g. `"40GB"`. Oldest blocks are deleted first, so history can end up shorter than `retentionTime`. Not a quota: leave room for the WAL, Loki and the OS. |
| `scrapeInterval` | `30s`   | Default scrape interval. HTTPS checks run every 60s; MySQL table sizes every 5m.                                                                          |
| `logs.retention` | `14d`   | How long Loki keeps logs.                                                                                                                                 |

Loki's push endpoint is exposed at `https://<domain>/loki/api/v1/push` with basic auth (user `alloy`).

## What is collected

### Hosts and services

The node role always runs the node exporter (CPU, memory, disks, network, systemd units) and a textfile collector. Service exporters switch on by themselves when the service runs on the host; set `node.exporters.<name>.enable` to override:

| Exporter               | Enabled when             | Notes                                                                             |
| ---------------------- | ------------------------ | --------------------------------------------------------------------------------- |
| `nginx` and `nginxlog` | nginx is enabled         | Per-site requests, status codes and response time histograms from the access log. |
| `phpfpm`               | PHP-FPM pools exist      | Per-pool processes, queue and slow requests.                                      |
| `mysqld`               | MySQL/MariaDB is enabled | Runs as its own socket-authenticated database user (`mysqld-exporter`).           |
| `postgres`             | PostgreSQL is enabled    | Runs as its own role with `pg_monitor`.                                           |
| `redis`                | Redis servers exist      |                                                                                   |
| `cadvisor`             | always                   | CPU, memory and I/O per application slice (`app-<name>.slice`).                   |

Collectors write textfiles the node exporter publishes:

| Collector      | How often                       | Publishes                                                                                                                                                                                                       |
| -------------- | ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Laravel queues | every minute                    | Pending, delayed and reserved jobs per queue, age of the oldest pending job, failed jobs, and whether the read succeeded (`ts1997_queue_collection_status`). A failed read is never reported as an empty queue. |
| Disk usage     | every 6 hours                   | Size and inodes per application directory, its largest subdirectories, and whether the scan was complete.                                                                                                       |
| Backups        | after each restic run and check | Result, last success, duration, snapshot and repository size, plus which backups are expected and their deadlines (see [Backups](#backups)).                                                                    |
| Certificates   | hourly                          | When the host's ACME renews the certificate each checked site serves (see [Certificates](#certificates)).                                                                                                       |

### Applications

Every `laravelSites`, `wordpressSites`, `symfonySites` and `staticSites` entry is an application in the inventory: it gets an `application` label, the components it uses (nginx, PHP-FPM, database, queue workers, …) are detected, and it is checked over HTTPS. Per site:

```nix
services.ts1997.laravelSites.shop.monitoring = {
  enable = true;                      # false leaves the site out of monitoring entirely
  environment = "production";        # defaults to the site's appEnv
  http = {
    enable = true;                    # false: no HTTPS check (and no SiteDown alert)
    path = "/up";                     # requested path, default "/" ("/up" for Laravel sites)
    validStatusCodes = [ ];           # empty = any 2xx; redirects are followed
  };
  apdex.threshold = 0.5;              # seconds; default 4
};
```

Anything else (a container, an upstream service, …) is added with `node.extraApplications`:

```nix
services.ts1997.monitoring.node.extraApplications = [
  { name = "matomo"; framework = "matomo"; domain = "stats.example.com"; database = "matomo"; }
];
```

Site alerts (down, unobserved, certificate, 5xx rate, queue backlog) only notify for `production`; other environments show up as info on the dashboards.

Laravel sites are checked at `/up`, the health route of Laravel 11 and newer. For an older application or one without it, set `monitoring.http.path = "/"` (or another route).

### HTTPS checks

The monitoring server's blackbox exporter requests `https://<domain><path>` of every site every 60 seconds (10 s timeout, IPv4 preferred, redirects followed) plus Grafana's own `/api/health`. A check is one target per URL, labelled with `server`, `application`, `environment` and `framework`; `instance` is the URL.

For a site behind Cloudflare Access or similar, set `validStatusCodes` (e.g. `[ 302 403 ]`) rather than expecting 200.

### Logs

With `node.logs.enable`, Alloy ships to Loki:

- the systemd journal (all services, including nginx's error log, which goes to stderr),
- each application's log files (Laravel `storage/logs/*.log`, including new daily files from their first line, PHP-FPM pool error logs),
- the nginx access log (only errors, slow requests and other notable lines; fast successful requests are dropped),
- the MySQL slow query log.

Labels are kept few: `server`, `application`, `environment`, `component`, `source`. The level is structured metadata (`level`, `severity`): filter with `{application="shop"} | level="error"`. Query strings and referrers in nginx lines are replaced by `?redacted` before shipping; the local log files keep them.

Log shipping also sets the databases' slow query logging (`node.logs.slowQueryThreshold`, default 2 s; `null` leaves the database settings alone). Other options: `logs.extraFiles` for additional files (`format`: `plain`, `json`, `monolog`, `php` or `docker`) and `logs.fileFormats` to change the format of a file that is already collected.

Alloy reads files of other users through `CAP_DAC_READ_SEARCH`, but agenix secrets, `/root`, `/etc/ssh`, ACME keys, database dumps, PostgreSQL's data and the sites' `.env` files are hidden from it.

Delivery is best effort: lost entries are reported (`LogsDropped`, `LogsDiscarded`), but lines never read (e.g. a file deleted before Alloy saw it) can't be.

### Backups

The restic jobs of `services.ts1997.restic` (and other root `services.restic.backups`) are monitored without further configuration when they run on the standard schedules:

|                  | Schedule                                         | Deadline                        |
| ---------------- | ------------------------------------------------ | ------------------------------- |
| Backup           | the template's nightly 03:30 (or NixOS' `daily`) | 26 hours since the last success |
| Repository check | the template's weekly Sunday check               | 8 days since the last success   |

Any other schedule needs an explicit deadline, or the job isn't expected (and the evaluation warns):

```nix
services.ts1997.restic.jobs.archive = {
  timerConfig.OnCalendar = "Mon 02:00";
  maxAgeHours = 192;
};
services.ts1997.restic.check.maxAgeHours = 400;  # if check.timerConfig is changed
```

A job that has never succeeded is overdue one deadline after it was first expected, so new jobs get one interval of grace. Backups running as another user than root aren't monitored (warning at evaluation). Removing a job removes its expectation and its old results.

### Certificates

ACME renews certificates on its own, so an approaching expiry date alone isn't a problem; a renewal that didn't happen is. For each checked site the host records when its ACME client should renew the certificate nginx serves for that domain (a third of the lifetime before expiry, half for short-lived certificates, or `validMinDays` when set). `CertificateRenewalOverdue` fires when that moment passed more than 4 days ago (the renewal timer's jitter plus margin) and the check still sees the old certificate. That also catches a renewed certificate nginx doesn't serve.

This only applies while the check sees one of the host's own certificates: the host publishes the fingerprints of its current and previous certificate, and the check reports the one it was served. A site behind a CDN or proxy that serves its own certificate, or without an ACME certificate on its host, is detected automatically; the dashboard then shows the certificate's expiry instead of a renewal schedule, and no renewal alert fires for it.

## Alerts

### Delivery

| Option                                  |                                                                                                                                                                 |
| --------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `alerting.receiver.slack.webhookFile`   | File with a Slack incoming webhook URL.                                                                                                                         |
| `alerting.receiver.discord.webhookFile` | File with a Discord webhook URL. Both may be set; alerts then go to both.                                                                                       |
| `alerting.enable`                       | Default `true`. `false` keeps collection and dashboards but generates no alert rules and no Alertmanager.                                                       |
| `alerting.requireDelivery`              | Fails the evaluation unless alerting is enabled, a receiver is set and the monitoring server monitors itself. Set it once someone is expected to act on alerts. |

Without a receiver the evaluation only warns, and alerts are visible in Grafana only.

| Severity   | Notified            | Repeated while firing | Mutable                |
| ---------- | ------------------- | --------------------- | ---------------------- |
| `critical` | yes                 | every 4 h             | no                     |
| `warning`  | yes                 | every 24 h            | by `muteTimeIntervals` |
| `info`     | no, dashboards only |                       |                        |

Alerts are grouped by `alertname`, `server` and `application` (wait 30 s for the first notification of a group, 5 m between updates); change it with `alerting.grouping.{groupBy,groupWait,groupInterval}`. Resolved alerts are sent too. Each message has the severity, alert, server and application, the summary and a link to the application's, server's or Fleet dashboard (at most 10 alerts per message).

When a host doesn't answer at all (`InstanceDown`), its `ExporterDown` alerts are suppressed. Nothing else is suppressed: site checks, backups and the monitoring stack's own alerts are independent of a host's scrape.

Quiet hours for warnings:

```nix
services.ts1997.monitoring.alerting.muteTimeIntervals.nights = [
  { times = [ { start_time = "22:00"; end_time = "24:00"; } ]; location = "Europe/Stockholm"; }
  { times = [ { start_time = "00:00"; end_time = "07:00"; } ]; location = "Europe/Stockholm"; }
];
```

Every interval needs a `location`. Rules keep evaluating; a warning that is still firing afterwards is sent then.

### Default alerts

Rules that depend on something (node exporters, HTTPS checks, Alloy, Loki) are only generated when some host has it.

| Alert                              | Fires when                                                                                                                                                                                             | For | Severity                                               |
| ---------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --- | ------------------------------------------------------ |
| **Sites**                          |                                                                                                                                                                                                        |     |                                                        |
| `SiteDown`                         | An HTTPS check failed (wrong status, timeout, TLS error); the last result within 30 m counts, so a check that stops reporting isn't taken as recovery. Grafana excluded.                               | 5m  | critical (production), info                            |
| `SiteUnobserved`                   | A check returns no result (the probe scrape fails or yields nothing), unless the blackbox exporter itself is down.                                                                                     | 5m  | warning (production), info                             |
| `CertificateRenewalOverdue`        | The served certificate wasn't renewed within 4 days of its renewal time.                                                                                                                               |     | warning, critical below 7 days left (production); info |
| `HighServerErrorRate`              | More than 5 % of a site's requests got a 5xx in the last 15 m (at least 20 requests).                                                                                                                  | 5m  | warning (production), info                             |
| `QueueBacklog`                     | A site's oldest queued job has waited over 30 minutes (database queues).                                                                                                                               | 5m  | warning (production), info                             |
| **Databases**                      |                                                                                                                                                                                                        |     |                                                        |
| `MySQLDown`                        | MySQL/MariaDB doesn't answer its exporter.                                                                                                                                                             | 2m  | critical                                               |
| `PostgreSQLDown`                   | PostgreSQL doesn't answer its exporter.                                                                                                                                                                | 2m  | critical                                               |
| `RedisDown`                        | Redis doesn't answer its exporter.                                                                                                                                                                     | 2m  | critical                                               |
| **Hosts**                          |                                                                                                                                                                                                        |     |                                                        |
| `InstanceDown`                     | The node exporter can't be scraped (host down, network or firewall).                                                                                                                                   | 2m  | critical                                               |
| `ExporterDown`                     | Any other exporter can't be scraped.                                                                                                                                                                   | 10m | warning                                                |
| `HighCpuUsage`                     | CPU above 85 %.                                                                                                                                                                                        | 15m | warning                                                |
| `HighLoad`                         | 15-minute load above 1.5 per core.                                                                                                                                                                     | 15m | info                                                   |
| `LowMemory`                        | Less than 10 % memory available.                                                                                                                                                                       | 10m | warning                                                |
| `DiskAlmostFull`                   | A filesystem above 85 %.                                                                                                                                                                               | 10m | warning                                                |
| `DiskFillingUp`                    | A filesystem above 70 % that will be full within 24 h at the 6 h trend.                                                                                                                                | 30m | warning                                                |
| `UnitFailed`                       | An important unit is failed: `acme-*`, `ts1997-*` collectors, restic jobs nobody monitors, nginx, PHP-FPM pools, MySQL, PostgreSQL, Redis, Laravel workers/schedulers, Alloy and the monitoring stack. | 5m  | warning                                                |
| **Backups**                        |                                                                                                                                                                                                        |     |                                                        |
| `BackupOverdue`                    | The last successful backup is older than the job's deadline, or it never succeeded since the job was added.                                                                                            |     | critical                                               |
| `BackupFailed`                     | The last backup run failed (and it isn't overdue yet).                                                                                                                                                 |     | warning                                                |
| `BackupCheckOverdue`               | The last successful repository check is older than its deadline.                                                                                                                                       |     | warning                                                |
| `BackupCheckFailed`                | The last repository check failed (and it isn't overdue yet).                                                                                                                                           |     | warning                                                |
| **Logs**                           |                                                                                                                                                                                                        |     |                                                        |
| `LogsDropped`                      | Alloy gave up on log entries (after retrying, or Loki rejected them) in the last 15 m.                                                                                                                 |     | warning                                                |
| `LogsDiscarded`                    | Loki discarded entries the sender didn't report.                                                                                                                                                       | 2m  | warning                                                |
| **Monitoring stack**               |                                                                                                                                                                                                        |     |                                                        |
| `GrafanaDown`                      | Grafana's HTTPS check fails.                                                                                                                                                                           | 5m  | warning                                                |
| `PrometheusRuleFailures`           | Rule evaluation failed in the last 15 m.                                                                                                                                                               |     | warning                                                |
| `PrometheusConfigReloadFailed`     | Prometheus couldn't reload its configuration.                                                                                                                                                          | 10m | warning                                                |
| `PrometheusTSDBCompactionsFailing` | Compaction failed in the last 6 h.                                                                                                                                                                     |     | warning                                                |
| `AlertmanagerNotificationsFailing` | A notification couldn't be delivered in the last 20 m.                                                                                                                                                 |     | critical                                               |
| `AlertmanagerConfigReloadFailed`   | Alertmanager couldn't reload its configuration.                                                                                                                                                        | 10m | warning                                                |

### Changing and adding alerts

`services.ts1997.monitoring.alerting.rules` is keyed by alert name. Every field of a default can be changed on its own; the others keep their defaults.

```nix
services.ts1997.monitoring.alerting.rules = {
  DiskAlmostFull.for = "15m";                         # just the duration
  LowMemory.labels.severity = "critical";             # just the severity
  HighLoad.enable = false;                            # drop a default
  InstanceDown.labels.team = "ops";                   # extra label, severity kept
  ExporterDown.annotations.runbook = "https://…";     # extra annotation
  SiteDown.expr = ''last_over_time(probe_success{job="blackbox", framework!="grafana", application!="legacy"}[30m]) == 0'';

  # A new rule: complete, with expr and labels.severity.
  LfeFailedJobs = {
    group = "applications";                           # default "custom"
    expr = ''increase(ts1997_queue_failed_jobs{application="lfe"}[1h]) > 10'';
    labels.severity = "warning";
    annotations.summary = "{{ $labels.application }} had more than 10 failed jobs in the last hour.";
  };
};
```

Fields: `enable`, `group`, `expr`, `for`, `keepFiringFor`, `labels` (with `severity`: `info`, `warning` or `critical`; it may be a template such as `{{ if eq $labels.environment "production" }}critical{{ else }}info{{ end }}`) and `annotations` (`summary` is shown in notifications). An unknown name without `expr` fails the evaluation, so a typo in a default's name can't silently do nothing. Validate a new expression against real data in Grafana's Explore first.

Useful metrics for custom rules: `probe_success`, `probe_http_status_code`, `ts1997_queue_jobs{state}`, `ts1997_queue_oldest_pending_seconds`, `ts1997_queue_failed_jobs`, `application:http_requests_5xx:rate5m`, `application:apdex:ratio_rate5m`, `application:cpu_usage_cores:rate5m`, `ts1997_backup_last_success_timestamp_seconds`, `ts1997_application_disk_bytes`.

## Dashboards

Grafana at `https://<domain>/` (user `admin`, password from `grafana.adminPasswordFile`). The dashboards are provisioned read-only; change them in [nix/monitoring/server/dashboards](../nix/monitoring/server/dashboards).

| Dashboard                              | Answers                                                                                                                                                                                                                                                                                                                                                                                                           |
| -------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Fleet** (`ts1997-overview`, home)    | What needs attention? Firing alerts are the incidents (critical, warning, info); _hints_ are early signs that never page (5xx or Apdex with at least 20 requests in 15 min, inodes, failed units without an alert, queue size, PHP-FPM saturation, database connections). Also server headroom and per-application service levels and resource use. The environment filter hides applications, never host issues. |
| **Server** (`ts1997-server`)           | What is constraining this host: utilization (of the whole host), stalls, which applications use it, filesystems, devices, services and logs.                                                                                                                                                                                                                                                                      |
| **Application** (`ts1997-application`) | Are users affected and why: HTTPS check (down if any checked URL fails), observed availability with its coverage, HTTP errors and latency, Apdex, certificate renewal, runtime (application CPU is in cores: 100 % is one busy vCPU), database, Redis, queue, disk, backups and logs.                                                                                                                             |
| **Node Exporter Full**                 | Every raw host metric.                                                                                                                                                                                                                                                                                                                                                                                            |

Missing data is shown as unknown, never as zero or healthy: "Not checked", "–" or "No data" mean there is no measurement. A failed queue read or a partial disk scan is labelled next to the figure it affects.

Logs: Grafana › Explore (Loki) or Drilldown › Logs. Metrics: Drilldown › Metrics.

## Day to day

- **An alert arrived**: follow its link. The Application or Server dashboard shows the affected part; the logs panel at the bottom has the matching log lines.
- **Silence an alert** (planned work): Alertmanager isn't public. Open a tunnel with `ssh -L 9093:127.0.0.1:9093 root@<monitoring server>` and use <http://localhost:9093>, or from your machine `amtool --alertmanager.url=http://localhost:9093 silence add alertname=SiteDown application=shop --duration=2h --comment="deploy"` (`amtool` is in `nixpkgs#prometheus-alertmanager`). Prometheus' own UI is reachable the same way on port 9090.
- **Retiring a site or host**: remove it from the configuration and rebuild the host _and_ the monitoring server before shutting it down; otherwise its checks report it as down.
- **A new site** is picked up when both its host and the monitoring server are rebuilt.
