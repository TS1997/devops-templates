{ lib, ... }:
{
  options = {
    slack.webhookFile = lib.mkOption {
      type = lib.types.str;
      description = "File with the Slack incoming webhook URL alerts are sent to.";
    };
  };
}
