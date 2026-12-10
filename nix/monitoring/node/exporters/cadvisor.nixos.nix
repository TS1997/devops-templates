{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  enabled = cfg.enable && cfg.exporters.cadvisor.enable;
  port = 9338;
in
{
  config = lib.mkMerge [
    { services.ts1997.monitoring.node.exporters.cadvisor.enable = lib.mkDefault true; }

    (lib.mkIf enabled {
      # CPU, memory and I/O of the per-app slices (see util.appSlice).
      services.cadvisor = {
        enable = true;
        listenAddress = "0.0.0.0";
        inherit port;
        extraOptions = [
          "--docker_only=true"
          "--raw_cgroup_prefix_whitelist=/ts1997.slice"
          "--housekeeping_interval=30s"
          "--enable_metrics=cpu,memory,diskIO"
          "--store_container_labels=false"
        ];
      };

    })

    {
      services.ts1997.monitoring.node.scrapeJobs.cadvisor = lib.mkIf enabled {
        inherit port;
        metricRelabelConfigs = [
          {
            source_labels = [ "id" ];
            regex = "/ts1997\\.slice/ts1997-[^/]+\\.slice";
            action = "keep";
          }
          {
            source_labels = [ "__name__" ];
            regex = "container_(cpu_usage_seconds_total|memory_working_set_bytes|memory_rss|blkio_device_usage_total)";
            action = "keep";
          }
          {
            source_labels = [ "id" ];
            regex = "/ts1997\\.slice/ts1997-(.+)\\.slice";
            target_label = "application";
          }
        ]
        # Slice names escape "-" as "\x2d" (util.appSlice); relabeling can only replace one at a time.
        ++ lib.genList (_: {
          source_labels = [ "application" ];
          regex = "(.*)\\\\x2d(.*)";
          replacement = "$1-$2";
          target_label = "application";
        }) 4
        ++ [
          {
            regex = "id|image|name";
            action = "labeldrop";
          }
        ];
      };
    }
  ];
}
