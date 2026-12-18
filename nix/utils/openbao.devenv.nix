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

    repository = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[a-z0-9][a-z0-9_.-]*");
      default = null;
      example = "weland-configurators";
      description = ''
        GitHub repository name, only for project secrets in apps/<repository>/. CI then logs in as
        app-<repository>-build, which openbao-apply creates for every kv/apps/<repo>/ folder;
        without it CI reads shared secrets only.
      '';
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
