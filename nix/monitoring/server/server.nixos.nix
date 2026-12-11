{ lib, util, ... }:
{
  imports = [
    ./prometheus.nixos.nix
    ./blackbox.nixos.nix
    ./grafana.nixos.nix
    ./alertmanager.nixos.nix
    ./loki.nixos.nix
  ];

  options.services.ts1997.monitoring.server = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/server-options.nixos.nix ];
    };
    default = { };
    description = "Central monitoring server (Prometheus, Alertmanager and Grafana).";
  };
}
