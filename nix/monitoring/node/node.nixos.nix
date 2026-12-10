{
  config,
  lib,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  port = toString config.services.prometheus.exporters.node.port;
in
{
  options.services.ts1997.monitoring.node = {
    enable = lib.mkEnableOption "Host metrics (node exporter) for the central monitoring server";

    allowFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "203.0.113.10" ];
      description = "IPv4 addresses allowed to scrape the exporters, usually the monitoring server.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.prometheus.exporters.node = {
      enable = true;
      enabledCollectors = [
        "systemd"
        "processes"
        "interrupts"
        "tcpstat"
      ];
    };

    networking.firewall.extraCommands = lib.concatMapStrings (ip: ''
      iptables -A nixos-fw -p tcp -s ${ip} --dport ${port} -j nixos-fw-accept
    '') cfg.allowFrom;
  };
}
