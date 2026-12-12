{ lib, name, ... }:
{
  options = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether the ${name} alert rule is generated.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "custom";
      description = "Prometheus rule group the alert is evaluated in.";
    };

    expr = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "PromQL expression; required for an enabled rule.";
    };

    for = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "How long the expression must hold before the alert fires.";
    };

    keepFiringFor = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "How long the alert keeps firing after the expression stops matching.";
    };

    labels = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Alert labels; `severity` (info, warning or critical) is required.";
    };

    annotations = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Alert annotations, such as `summary`.";
    };
  };
}
