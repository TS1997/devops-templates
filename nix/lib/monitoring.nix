{
  # Builds `services.ts1997.monitoring.server.hosts` from the infrastructure nodes (`{ <name> = { ip; }; }`)
  # and each host's `services.ts1997.monitoring.node.export`. Nodes without a configuration are skipped.
  hostsFrom =
    { nodes, configurations }:
    builtins.mapAttrs (
      name: node:
      let
        inherit (configurations.${name}.config.services.ts1997.monitoring.node) export;
      in
      {
        address = node.ip;
        inherit (export) exporters applications;
      }
    ) (builtins.intersectAttrs configurations nodes);
}
