{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  file = "${cfg.textfileDirectory}/fail2ban.prom";

  # Parses the table of `fail2ban-client stats`: jail ║ backend ║ failed now │ total ║ banned now │ total.
  stats = pkgs.writeText "ts1997-fail2ban.awk" ''
    function trim(s) {
      gsub(/^[ \t]+|[ \t]+$/, "", s)
      return s
    }
    function emit(name, type, help, values,   i) {
      print "# HELP " name " " help
      print "# TYPE " name " " type
      for (i = 1; i <= n; i++) printf "%s{jail=\"%s\"} %s\n", name, jails[i], values[jails[i]]
    }
    NF >= 6 && trim($3) ~ /^[0-9]+$/ {
      jail = trim($1)
      jails[++n] = jail
      failed[jail] = trim($3)
      failedTotal[jail] = trim($4)
      banned[jail] = trim($5)
      bannedTotal[jail] = trim($6)
    }
    END {
      if (!n) exit
      emit("ts1997_fail2ban_banned", "gauge", "Addresses currently banned per jail.", banned)
      emit("ts1997_fail2ban_banned_total", "counter", "Bans per jail since fail2ban started.", bannedTotal)
      emit("ts1997_fail2ban_failed", "gauge", "Failures currently counted towards a ban per jail.", failed)
      emit("ts1997_fail2ban_failed_total", "counter", "Failures per jail since fail2ban started.", failedTotal)
    }
  '';

  script = pkgs.writeShellScript "ts1997-fail2ban" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .fail2ban.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    if output=$(fail2ban-client stats 2>/dev/null); then up=1; else up=0; output=""; fi
    {
      echo "# HELP ts1997_fail2ban_up Whether fail2ban answered."
      echo "# TYPE ts1997_fail2ban_up gauge"
      echo "ts1997_fail2ban_up $up"
      printf '%s\n' "$output" | awk -F '║|│' -f ${stats}
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && config.services.fail2ban.enable) {
    systemd.services.ts1997-fail2ban = {
      description = "Record fail2ban bans for monitoring";
      after = [ "fail2ban.service" ];
      path = [
        config.services.fail2ban.package
        pkgs.coreutils
        pkgs.gawk
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = script;
      };
    };

    systemd.timers.ts1997-fail2ban = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "1min";
      };
    };
  };
}
