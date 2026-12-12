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

  probed = map (app: {
    inherit (app) name;
    host = urlHost app.probe.url;
    inherit (app.probe) certificateFromHost;
  }) (lib.filter (app: app.probe.url != "") cfg.applications);

  # The monitoring server's Grafana check (blackbox.nixos.nix) is labelled application="grafana".
  candidates =
    lib.filter (app: app.certificateFromHost) probed
    ++ lib.optional server.enable {
      name = "grafana";
      host = server.domain;
    };

  watched = lib.filter (app: app.certificate != null) (
    map (app: app // { certificate = acmeCertificate app.host; }) candidates
  );
  unknown = lib.filter (app: acmeCertificate app.host == null) candidates;

  # Mirrors the ACME module's renewal check: validMinDays, else a third (half below 10 days) of the lifetime.
  script = pkgs.writeShellScript "ts1997-certificates" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .certificates.XXXXXX)
    trap 'rm -f "$tmp"' EXIT

    lead() {
      local app=$1 cert=$2/cert.pem min_days=$3 start end total lead
      [[ -r $cert ]] || return 0
      if [[ -n $min_days ]]; then
        lead=$((min_days * 86400))
      else
        start=$(date -d "$(openssl x509 -in "$cert" -noout -startdate | cut -d= -f2)" +%s) || return 0
        end=$(date -d "$(openssl x509 -in "$cert" -noout -enddate | cut -d= -f2)" +%s) || return 0
        total=$((end - start))
        if ((total < 864000)); then lead=$((total / 2)); else lead=$((total / 3)); fi
      fi
      echo "ts1997_tls_renewal_lead_seconds{application=\"$app\"} $lead"
    }

    {
      echo "# HELP ts1997_tls_renewal_lead_seconds How long before expiry this host's ACME renews the certificate the HTTPS check sees."
      echo "# TYPE ts1997_tls_renewal_lead_seconds gauge"
      ${lib.concatMapStrings (app: ''
        lead ${lib.escapeShellArg app.name} ${lib.escapeShellArg app.certificate.directory} ${
          lib.escapeShellArg (
            lib.optionalString (app.certificate.validMinDays != null) (toString app.certificate.validMinDays)
          )
        }
      '') watched}
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && candidates != [ ]) {
    warnings = map (
      app:
      "services.ts1997.monitoring.node: ${app.name} is checked at ${app.host}, but no nginx virtual host here has an ACME certificate for it, so its renewal isn't watched. If a CDN or proxy serves the certificate, set its monitoring.http.certificateFromHost = false."
    ) unknown;

    systemd.services.ts1997-certificates = {
      description = "Record certificate renewal schedules for monitoring";
      path = [
        pkgs.coreutils
        pkgs.openssl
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
