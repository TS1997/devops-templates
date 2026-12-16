{
  config,
  lib,
  util,
  ...
}:
let
  cfg = config.services.ts1997.fail2ban;
  nginxAccessLog = "/var/log/nginx/access.log";
in
{
  options.services.ts1997.fail2ban = lib.mkOption {
    type = util.submodule {
      imports = [ ./options/fail2ban-options.base.nix ];
    };
    default = { };
    description = "fail2ban configuration.";
  };

  config = lib.mkIf cfg.enable {
    # fail2ban refuses to start when a jail's logpath doesn't exist yet (fresh host, no vhosts).
    systemd.tmpfiles.rules = lib.mkIf config.services.nginx.enable [
      "f ${nginxAccessLog} 0640 ${config.services.nginx.user} ${config.services.nginx.group} -"
    ];

    services.fail2ban = {
      enable = true;

      maxretry = lib.mkDefault 3;
      bantime = lib.mkDefault "1h";

      # Repeat offenders: 1h, 2h, 4h, ... capped at one week, counted across all jails.
      bantime-increment = {
        enable = lib.mkDefault true;
        factor = lib.mkDefault "1";
        maxtime = lib.mkDefault "1w";
        rndtime = lib.mkDefault "10m";
        overalljails = lib.mkDefault true;
      };

      # Never ban Cloudflare edges; proxied traffic would otherwise be cut off for everyone.
      ignoreIP = import ./cloudflare-ips.nix ++ cfg.ignoreIP;

      jails = lib.mkMerge [
        {
          DEFAULT.settings.findtime = lib.mkDefault "1h";

          sshd.settings = {
            mode = lib.mkDefault "aggressive";
            maxretry = lib.mkDefault 3;
          };
        }

        (lib.mkIf config.services.nginx.enable {
          # Error log goes to journald (logError = "stderr"), so these use the default systemd backend.
          nginx-http-auth.settings.port = "http,https";
          nginx-forbidden.settings.port = "http,https";
          nginx-limit-req.settings.port = "http,https";

          # Access log is a file, so these need a file backend.
          nginx-botsearch.settings = {
            port = "http,https";
            backend = "auto";
            logpath = nginxAccessLog;
            maxretry = lib.mkDefault 2;
          };
          nginx-bad-request.settings = {
            port = "http,https";
            backend = "auto";
            logpath = nginxAccessLog;
            maxretry = lib.mkDefault 5;
          };
        })
      ];
    };
  };
}
