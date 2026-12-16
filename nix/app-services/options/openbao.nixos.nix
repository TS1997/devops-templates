{ lib, ... }:
{
  options.openbao.project = lib.mkOption {
    type = lib.types.nullOr (lib.types.strMatching "[a-z0-9]+(-[a-z0-9]+)*");
    default = null;
    example = "weland-configurators";
    description = "GitHub repository name and OpenBao project slug. Leave unset to skip build access.";
  };
}
