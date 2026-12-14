{
  lib,
  pkgs,
  util,
  ...
}:
let
  inherit (lib) mkOption types;

  # A runtime path such as /run/agenix/x; never a Nix path, which would copy the secret into the store.
  secretFile =
    description:
    mkOption {
      type = types.nullOr (types.strMatching "/.+");
      default = null;
      inherit description;
    };
in
{
  options = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether the monitoring server evaluates alert rules and runs Alertmanager. When disabled,
        collection, recording rules and dashboards keep working without any notification path.
      '';
    };

    requireDelivery = lib.mkEnableOption ''
      The delivery path required for staffed monitoring: alerting enabled and at least one human
      receiver. Evaluation fails if either is missing
    '';

    # Both may be set; alerts then go to both.
    receivers = {
      slack.webhookFile = secretFile "File with the Slack incoming webhook URL human alerts are sent to.";
      discord.webhookFile = secretFile "File with the Discord webhook URL human alerts are sent to.";
    };

    grouping = {
      groupBy = mkOption {
        type = types.listOf types.str;
        default = [
          "alertname"
          "server"
          "application"
        ];
        description = "Labels alerts are grouped into one notification by.";
      };

      groupWait = mkOption {
        type = types.str;
        default = "30s";
        description = "How long to wait for more alerts of a new group before notifying.";
      };

      groupInterval = mkOption {
        type = types.str;
        default = "5m";
        description = "How long to wait before notifying about new alerts in an existing group.";
      };
    };

    muteTimeIntervals = mkOption {
      type = types.attrsOf (types.listOf (pkgs.formats.yaml { }).type);
      default = { };
      example = {
        weekend = [
          {
            weekdays = [
              "saturday"
              "sunday"
            ];
            location = "Europe/Stockholm";
          }
        ];
      };
      description = ''
        Named Alertmanager time intervals that mute warning notifications. Every interval needs an
        explicit `location`. Critical alerts are never muted, and rules keep evaluating.
      '';
    };

    rules = mkOption {
      type = types.attrsOf (
        util.submodule {
          imports = [ ./alert-rule-options.nixos.nix ];
        }
      );
      default = { };
      example = lib.literalExpression ''
        {
          DiskAlmostFull.for = "15m";
          HighLoad.enable = false;
          FailedJobs = {
            expr = "increase(ts1997_queue_failed_jobs[1h]) > 10";
            labels.severity = "warning";
            annotations.summary = "{{ $labels.application }} had more than 10 failed jobs in the last hour.";
          };
        }
      '';
      description = ''
        Alert rules keyed by alert name. The shared defaults can be changed per field or disabled;
        any other name must be a complete rule with `expr` and `labels.severity`.
      '';
    };
  };
}
