{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  alerting = config.services.ts1997.monitoring.alerting;
  hostName = config.networking.hostName;

  # Unique exporter names across all hosts.
  exporterNames = lib.unique (
    lib.concatMap (host: lib.attrNames host.exporters) (lib.attrValues cfg.hosts)
  );

  # Hosts that have a specific exporter.
  hostsWith = exporter: lib.filterAttrs (_: host: host.exporters ? ${exporter}) cfg.hosts;

  # Prometheus has one scrape config per job, so these must be the same on every host.
  policyConflicts = lib.concatMap (
    exporter:
    let
      hosts = hostsWith exporter;
      values = field: lib.mapAttrsToList (_: host: host.exporters.${exporter}.${field}) hosts;
      describe =
        field:
        "job ${exporter}: `${field}` differs between ${lib.concatStringsSep ", " (lib.attrNames hosts)}.";
    in
    map describe (
      lib.filter (field: lib.length (lib.unique (values field)) > 1) [
        "params"
        "interval"
        "metricRelabelConfigs"
      ]
    )
  ) exporterNames;

  # Slice names escape "-" as "\x2d" (util.appSlice) and a replacement decodes one; repeat for the longest name.
  sliceDecoder =
    let
      hyphens = lib.concatMap (
        host: map (app: lib.length (lib.splitString "-" app.name) - 1) host.applications
      ) (lib.attrValues cfg.hosts);
    in
    lib.genList (_: {
      source_labels = [ "application" ];
      regex = "(.*)\\\\x2d(.*)";
      replacement = "$1-$2";
      target_label = "application";
    }) (lib.foldl' lib.max 4 hyphens);

  # Multi-target exporters get `?target=` from the target address and are scraped on
  # the exporter address, carried in a temporary label.
  multiTargetRelabelConfigs = [
    {
      source_labels = [
        "__exporter_address"
        "__address__"
      ];
      regex = ".+;(.+)";
      target_label = "__param_target";
    }
    {
      source_labels = [ "__exporter_address" ];
      regex = "(.+)";
      target_label = "__address__";
    }
  ];

  scrapeConfig =
    exporter:
    let
      hosts = hostsWith exporter;
      jobs = lib.mapAttrsToList (_: host: host.exporters.${exporter}) hosts;
      first = lib.head jobs;
    in
    {
      job_name = exporter;
      static_configs = lib.concatLists (
        lib.mapAttrsToList (
          name: host:
          let
            job = host.exporters.${exporter};
            address = "${host.address}:${toString job.port}";
            labels = host.labels // {
              instance = name;
              server = name;
              __metrics_path__ = job.metricsPath;
            };
          in
          if job.targets == [ ] then
            [
              {
                targets = [ address ];
                inherit labels;
              }
            ]
          else
            map (target: {
              targets = [ target.address ];
              labels = labels // target.labels // { __exporter_address = address; };
            }) job.targets
        ) hosts
      );
      relabel_configs = lib.optionals (lib.any (job: job.targets != [ ]) jobs) multiTargetRelabelConfigs;
      metric_relabel_configs =
        first.metricRelabelConfigs ++ lib.optionals (exporter == "cadvisor") sliceDecoder;
    }
    // lib.optionalAttrs (first.params != { }) { inherit (first) params; }
    // lib.optionalAttrs (first.interval != null) { scrape_interval = first.interval; };

  # Meta scrape configurations for the monitoring stack on this host.
  metaScrapeConfig = job: port: {
    job_name = job;
    static_configs = [
      {
        targets = [ "127.0.0.1:${toString port}" ];
        labels = {
          instance = hostName;
          server = hostName;
        };
      }
    ];
  };

  # The monitoring stack on this host.
  metaScrapeConfigs =
    lib.mapAttrsToList metaScrapeConfig {
      prometheus = config.services.prometheus.port;
      grafana = config.services.grafana.settings.server.http_port;
      blackbox-exporter = config.services.prometheus.exporters.blackbox.port;
    }
    ++ lib.optional alerting.enable (
      metaScrapeConfig "alertmanager" config.services.prometheus.alertmanager.port
    )
    ++ lib.optional cfg.logs.enable (
      metaScrapeConfig "loki" config.services.loki.configuration.server.http_listen_port
    );

  rulesFile = name: groups: (pkgs.formats.yaml { }).generate "${name}.yml" { inherit groups; };

  # The server's own disks and data mounts are only watched through its node role.
  selfHost = cfg.hosts.${hostName} or null;
  selfDuplicates = lib.attrNames (
    lib.filterAttrs (
      name: host: name != hostName && selfHost != null && host.address == selfHost.address
    ) cfg.hosts
  );

  # Coverage information for the server itself, ensuring it is monitored correctly.
  selfCoverage =
    if !config.services.ts1997.monitoring.node.enable then
      "its node role (services.ts1997.monitoring.node.enable) is disabled."
    else if selfHost == null || !(selfHost.exporters ? node) then
      "no `node` job for it in `hosts.${hostName}` (keys must match networking.hostName)."
    else if selfDuplicates != [ ] then
      "`hosts.${hostName}` and ${lib.concatStringsSep ", " selfDuplicates} scrape the same address."
    else
      null;

  enabledRules = lib.filterAttrs (_: rule: rule.enable) alerting.rules;

  # Render a single alert rule into the Prometheus rule format.
  renderRule =
    name: rule:
    lib.filterAttrs (_: value: value != null && value != { }) {
      alert = name;
      inherit (rule)
        expr
        for
        labels
        annotations
        ;
      keep_firing_for = rule.keepFiringFor;
    };

  # Sorted by group and alert name, so the output doesn't depend on definition order.
  alertGroups = map (group: {
    name = group;
    rules = lib.mapAttrsToList renderRule (lib.filterAttrs (_: rule: rule.group == group) enabledRules);
  }) (lib.sort lib.lessThan (lib.unique (lib.mapAttrsToList (_: rule: rule.group) enabledRules)));

  severities = [
    "info"
    "warning"
    "critical"
  ];

  # Assertions for alert rules, ensuring they are correctly defined.
  ruleAssertions = lib.concatLists (
    lib.mapAttrsToList (
      name: rule:
      let
        severity = rule.labels.severity or "";
      in
      [
        {
          assertion = rule.expr != null && builtins.match "[[:space:]]*" rule.expr == null;
          message = "services.ts1997.monitoring.alerting.rules.${name} is enabled but has no `expr`; a new rule must be complete.";
        }
        {
          assertion =
            lib.elem severity severities
            # Templated per series; covered by promtool rule tests.
            || lib.hasInfix "{{" severity;
          message = "services.ts1997.monitoring.alerting.rules.${name}.labels.severity must be one of ${lib.concatStringsSep ", " severities}, not \"${severity}\".";
        }
      ]
    ) enabledRules
  );
in
{
  imports = [ ./rules/default.nix ];

  config = lib.mkIf cfg.enable {
    assertions =
      lib.optionals alerting.enable ruleAssertions
      ++ [
        {
          assertion = policyConflicts == [ ];
          message = "services.ts1997.monitoring.server.hosts: ${lib.concatStringsSep " " policyConflicts}";
        }
      ]
      ++ lib.optional (alerting.enable && alerting.requireDelivery) {
        assertion = selfCoverage == null;
        message = "services.ts1997.monitoring.alerting.requireDelivery needs the monitoring server itself monitored: ${toString selfCoverage}";
      };

    warnings =
      lib.optional (
        selfCoverage != null && !(alerting.enable && alerting.requireDelivery)
      ) "services.ts1997.monitoring.server: ${selfCoverage}"
      ++ lib.mapAttrsToList (
        name: _:
        "services.ts1997.monitoring.server.hosts.${name} has no scrape jobs; is its node role enabled?"
      ) (lib.filterAttrs (_: host: host.exporters == { }) cfg.hosts);

    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      retentionTime = cfg.retentionTime;
      extraFlags = lib.optional (
        cfg.retentionSize != null
      ) "--storage.tsdb.retention.size=${cfg.retentionSize}";
      globalConfig.scrape_interval = cfg.scrapeInterval;

      scrapeConfigs = lib.mkMerge [
        (map scrapeConfig exporterNames)
        (lib.mkAfter metaScrapeConfigs)
      ];

      ruleFiles = [
        (rulesFile "recording-rules" [ (import ./rules/recording.nix) ])
      ]
      ++ lib.optional (alerting.enable && alertGroups != [ ]) (rulesFile "alerts" alertGroups);
    };
  };
}
