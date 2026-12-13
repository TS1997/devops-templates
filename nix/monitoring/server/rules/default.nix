# The shared default alert rules, registered once. Deployments override them per field through
# `services.ts1997.monitoring.alerting.rules`.
{ config, lib, ... }:
let
  monitoring = config.services.ts1997.monitoring;
  hosts = lib.attrValues monitoring.server.hosts;

  context = {
    anyHostExports = job: lib.any (host: host.exporters ? ${job}) hosts;
    anyProbedApplication = lib.any (host: lib.any (app: app.probe.url != "") host.applications) hosts;
    logsServer = monitoring.server.logs.enable;
  };

  families = map (file: import file context) [
    ./node.nix
    ./meta.nix
    ./probes.nix
    ./logs.nix
    ./backups.nix
    ./services.nix
    ./applications.nix
  ];

  # Apply default values to alert rules, ensuring that every leaf has a default so overriding one field or label keeps the others.
  asDefault =
    group: rule:
    lib.mapAttrs (_: lib.mkDefault) (
      removeAttrs rule [
        "labels"
        "annotations"
      ]
      // {
        inherit group;
      }
    )
    // {
      labels = lib.mapAttrs (_: lib.mkDefault) (rule.labels or { });
      annotations = lib.mapAttrs (_: lib.mkDefault) (rule.annotations or { });
    };
in
{
  config.services.ts1997.monitoring.alerting.rules = lib.mkIf (
    monitoring.server.enable && monitoring.alerting.enable
  ) (lib.mkMerge (map (family: lib.mapAttrs (_: asDefault family.name) family.rules) families));
}
