{
  # Builds `services.ts1997.monitoring.server.hosts` from the infrastructure nodes (`{ <name> = { ip; }; }`)
  # and each host's `services.ts1997.monitoring.node.export`. Nodes without a configuration are skipped.
  hostsFrom =
    { nodes, configurations }:
    let
      enrolled = builtins.intersectAttrs configurations nodes;
      skipped = builtins.filter (name: !(configurations ? ${name})) (builtins.attrNames nodes);
      # Metrics use the node key as `server`, logs the host name.
      renamed = builtins.filter (name: configurations.${name}.config.networking.hostName != name) (
        builtins.attrNames enrolled
      );
      warn =
        names: message: value:
        if names == [ ] then
          value
        else
          builtins.trace "warning: lib.monitoring.hostsFrom: ${message}: ${builtins.concatStringsSep ", " names}" value;
    in
    warn skipped "no configuration, not monitored" (
      warn renamed "networking.hostName differs from the node name" (
        builtins.mapAttrs (
          name: node:
          let
            inherit (configurations.${name}.config.services.ts1997.monitoring.node) export;
          in
          {
            address = node.ip;
            inherit (export) exporters applications;
          }
        ) enrolled
      )
    );
}
