---
name: grafana-local-dev
description: "Use when starting a local Grafana preview or editing, provisioning, or visually testing this repository’s Fleet, Server, and Application dashboards with Grafana 13, Dashboard v2, and gcx."
---

# Local Grafana dashboard development

## Connect to a local preview

1. Work from the repository root in its Nix dev shell (`gcx` is on `PATH`). Use loopback services only. Never point a local datasource or CLI context at production. Use synthetic data or an already approved local replay; keep captures, credentials and runtime databases outside Git.
2. Reuse the disposable preview at `http://127.0.0.1:13000` if it is running. For a fresh preview, bind Grafana 13 to `127.0.0.1`, use a private temporary data directory, and configure a **file** dashboard provider whose `options.path` is the absolute path to `nix/monitoring/server/dashboards`. Mirror the default local Prometheus datasource from `nix/monitoring/server/grafana.nixos.nix`; for log tests, provision local Loki with UID `loki` as in `nix/monitoring/server/loki.nixos.nix`. On Nixpkgs versions that package native datasources separately, make the `prometheus` and `loki` plugins available to the disposable Grafana process.
3. Set `GCX_CONFIG` to a private, preview-only YAML file. Do not change the user's default context. For an anonymous local Viewer, the complete config is:

   ```yaml
   current-context: local
   contexts:
     local:
       stack: local
   stacks:
     local:
       grafana:
         server: http://127.0.0.1:13000
         org-id: 1
   ```

4. Verify the destination, Grafana version, and datasource health before editing. Use the UID returned by the datasource list, not a production UID:

   ```sh
   gcx --context local api /api/health
   gcx --context local api /api/datasources | jq -r '.[] | [.type, .uid, .url] | @tsv'
   gcx --context local api "/api/datasources/uid/$PROMETHEUS_UID/health"
   ```

## Edit one dashboard at a time

The JSON files under `nix/monitoring/server/dashboards` are the source of truth. Edit them on disk, not through the Grafana save button. Keep their UIDs, cross-dashboard links and the NixOS home dashboard path stable. The Nix provider also packages the pinned Node Exporter Full dashboard for raw host diagnostics.

| Resource UID         | Question it should answer                                                                                                                                            |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ts1997-overview`    | Which servers or sites need attention? Compare host headroom, then follow an issue or rank application slices. Environment filters apply to applications, not hosts. |
| `ts1997-server`      | What is constraining this host? Compare utilization and stalls, identify application owners, then investigate filesystems, devices, services or logs.                |
| `ts1997-application` | Are users affected, and what changed? Start with probes, HTTP errors and latency. Follow up with runtime demand, data and recovery, or logs.                         |

After a meaningful edit, wait for the file provider and read the changed resource back. Substitute the UID from the table:

```sh
uid=ts1997-overview
gcx --context local api "/apis/dashboard.grafana.app/v2/namespaces/default/dashboards/$uid" |
  jq '{generation: .metadata.generation, title: .spec.title, layout: .spec.layout.kind}'
```

Confirm the changed panel or layout is present, reload `/d/<uid>` in the **local** browser, and inspect its actual values and appearance. For a replay, select the capture's **absolute time range**; `now` may be outside it. Check each iteration before moving on to another dashboard.

## Verify the investigation path

- Start at Fleet, scope the environment, and follow a host and an application link. Verify the destination variables and time range. Check desktop and phone widths, including whether the important table columns are actually visible.
- Evaluate changed PromQL against local Prometheus. Host utilization is a percentage of total host capacity. For application and service CPU, keep the query in cores and use Grafana's `percentunit`: `0.0025` renders as `0.25%`, and `100%` means one busy vCPU. Multi-vCPU workloads can exceed `100%`. Not every inventoried application has its own slice, and shared database CPU is not application CPU.
- Try a host with no apps, an app without its own slice, an optional component, and a time range with no samples. Missing telemetry must not look like zero consumption or a healthy site. For log changes, test the level and search filters with synthetic local entries.
- Exercise both a short and a longer range. The application baseline is a prior 24-hour median excluding the latest 15 minutes. Disk forecasts require positive growth and historical samples; **No estimate** does not mean **Not growing**. Do not claim a short replay validates long-term trends.
- If provisioning changed, build the local Nix provider output and verify the three UIDs, the home dashboard and the raw-host link in the preview. Report what rendered, what data was available, and anything that could not be exercised. Do not deploy as part of this workflow.
