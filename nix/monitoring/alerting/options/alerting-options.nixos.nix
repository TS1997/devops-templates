{ lib, ... }:
{
  options = {
    slack.webhookFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "File with the Slack incoming webhook URL alerts are sent to; null sends nothing.";
    };

    deadMansSwitch.urlFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/agenix/healthchecks-url";
      description = ''
        File with a URL (e.g. a healthchecks.io ping URL) that the always-firing Watchdog alert
        is posted to every 5 minutes, so an external service notices when monitoring is down.
      '';
    };
  };
}
