{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  apps = lib.filter (app: app.directory != null) cfg.applications;
  file = "${cfg.textfileDirectory}/disk-usage.prom";

  script = pkgs.writeShellScript "ts1997-disk-usage" ''
    set -euo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .disk-usage.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    {
      echo "# HELP ts1997_application_disk_bytes Size of the application directory."
      echo "# TYPE ts1997_application_disk_bytes gauge"
      echo "# HELP ts1997_application_disk_inodes Number of inodes in the application directory."
      echo "# TYPE ts1997_application_disk_inodes gauge"
      ${lib.concatMapStrings (app: ''
        if [ -d ${lib.escapeShellArg app.directory} ]; then
          bytes=$(du -sx --block-size=1 ${lib.escapeShellArg app.directory} | cut -f1)
          inodes=$(du -sx --inodes ${lib.escapeShellArg app.directory} | cut -f1)
          echo 'ts1997_application_disk_bytes{application="${app.name}"}' "$bytes"
          echo 'ts1997_application_disk_inodes{application="${app.name}"}' "$inodes"
        fi
      '') apps}
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && apps != [ ]) {
    systemd.services.ts1997-disk-usage = {
      description = "Measure disk usage per application for monitoring";
      path = [ pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = script;
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.ts1997-disk-usage = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "10min";
        OnUnitActiveSec = "6h";
        RandomizedDelaySec = "10min";
      };
    };
  };
}
