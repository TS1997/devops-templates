{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  server = config.services.ts1997.monitoring.server;
  file = "${cfg.textfileDirectory}/certificates.prom";

  urlHost = url: lib.head (lib.splitString "/" (lib.removePrefix "https://" url));

  # Virtual hosts that use ACME for certificates.
  acmeVhosts = lib.filter (vhost: vhost.enableACME || vhost.useACMEHost != null) (
    lib.mapAttrsToList (
      name: vhost: vhost // { serverName = if vhost.serverName != null then vhost.serverName else name; }
    ) config.services.nginx.virtualHosts
  );

  # The ACME certificate nginx serves for a host name, as the nginx module picks it.
  acmeCertificate =
    host:
    let
      vhost = lib.findFirst (
        vhost: vhost.serverName == host || lib.elem host vhost.serverAliases
      ) null acmeVhosts;
      name = if vhost.useACMEHost != null then vhost.useACMEHost else vhost.serverName;
    in
    if vhost == null then
      null
    else
      { inherit (config.security.acme.certs.${name}) directory validMinDays; };

  # Applications that are probed by the monitoring node.
  probed = map (app: {
    inherit (app) name;
    host = urlHost app.probe.url;
  }) (lib.filter (app: app.probe.url != "") cfg.applications);

  # The monitoring server's Grafana check (blackbox.nixos.nix) is labelled application="grafana".
  candidates =
    probed
    ++ lib.optional server.enable {
      name = "grafana";
      host = server.domain;
    };

  # Applications that have ACME certificates and are watched by the monitoring node.
  watched = lib.filter (app: app.certificate != null) (
    map (app: app // { certificate = acmeCertificate app.host; }) candidates
  );

  # Mirrors the ACME module's renewal check: validMinDays, else a third (half below 10 days) of the lifetime.
  # The fingerprints (current and the one before it) let the server tell this host's certificate from a CDN's.
  script = pkgs.writeShellScript "ts1997-certificates" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .certificates.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    leads=()
    infos=()

    known() { # application, role
      sed -n "s/^ts1997_tls_host_certificate_info{application=\"$1\",fingerprint_sha256=\"\([0-9a-f]*\)\",role=\"$2\"} 1$/\1/p" ${file} 2>/dev/null
    }

    certificate() {
      local app=$1 cert=$2/cert.pem min_days=$3 start end total lead current previous before
      [[ -r $cert ]] || return 0
      if [[ -n $min_days ]]; then
        lead=$((min_days * 86400))
      else
        start=$(date -d "$(openssl x509 -in "$cert" -noout -startdate | cut -d= -f2)" +%s) || return 0
        end=$(date -d "$(openssl x509 -in "$cert" -noout -enddate | cut -d= -f2)" +%s) || return 0
        total=$((end - start))
        if ((total < 864000)); then lead=$((total / 2)); else lead=$((total / 3)); fi
      fi
      current=$(openssl x509 -in "$cert" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d : | tr A-F a-f) || return 0
      before=$(known "$app" current)
      previous=$(known "$app" previous)
      [[ -n $before && $before != "$current" ]] && previous=$before
      leads+=("ts1997_tls_renewal_lead_seconds{application=\"$app\"} $lead")
      infos+=("ts1997_tls_host_certificate_info{application=\"$app\",fingerprint_sha256=\"$current\",role=\"current\"} 1")
      [[ -n $previous ]] && infos+=("ts1997_tls_host_certificate_info{application=\"$app\",fingerprint_sha256=\"$previous\",role=\"previous\"} 1")
    }

    ${lib.concatMapStrings (app: ''
      certificate ${lib.escapeShellArg app.name} ${lib.escapeShellArg app.certificate.directory} ${
        lib.escapeShellArg (
          lib.optionalString (app.certificate.validMinDays != null) (toString app.certificate.validMinDays)
        )
      }
    '') watched}
    {
      echo "# HELP ts1997_tls_renewal_lead_seconds How long before expiry this host's ACME renews the certificate of the checked site."
      echo "# TYPE ts1997_tls_renewal_lead_seconds gauge"
      printf '%s\n' "''${leads[@]}"
      echo "# HELP ts1997_tls_host_certificate_info SHA-256 fingerprints of this host's current and previous certificate for the checked site."
      echo "# TYPE ts1997_tls_host_certificate_info gauge"
      printf '%s\n' "''${infos[@]}"
    } | grep -v '^$' > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && candidates != [ ]) {
    systemd.services.ts1997-certificates = {
      description = "Record certificate renewal schedules for monitoring";
      path = with pkgs; [
        coreutils
        openssl
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = script;
      };
    };

    systemd.timers.ts1997-certificates = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitActiveSec = "1h";
      };
    };
  };
}
