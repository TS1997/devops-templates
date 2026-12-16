{ lib, ... }:
{
  options = {
    enable = lib.mkEnableOption "fail2ban with sshd and nginx jails, bans increasing for repeat offenders";

    ignoreIP = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "203.0.113.10" ];
      description = "Addresses or CIDR ranges that are never banned, in addition to Cloudflare's.";
    };
  };
}
