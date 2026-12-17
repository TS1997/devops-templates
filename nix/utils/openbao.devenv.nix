{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.openbao;
in
{
  options.services.ts1997.openbao = {
    address = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "https://[^/]+");
      default = null;
      example = "https://credentials.example.com";
      description = "OpenBao origin for `bao` in the shell (sign in with `bao login -method=oidc`) and services.ts1997.secrets. Unset leaves both out.";
    };

    project = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[a-z0-9]+(-[a-z0-9]+)*");
      default = null;
      example = "weland-configurators";
      description = "GitHub repository name: OpenBao reads apps/<project>/ and CI logs in as app-<project>-build.";
    };
  };

  config = lib.mkIf (cfg.address != null) {
    packages = [ pkgs.openbao ];
    env = {
      BAO_ADDR = cfg.address;
      BAO_DISABLE_REDIRECTS = "true";
    };
  };
}
