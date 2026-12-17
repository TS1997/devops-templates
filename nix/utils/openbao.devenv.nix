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
  options.services.ts1997.openbao.address = lib.mkOption {
    type = lib.types.nullOr (lib.types.strMatching "https://[^/]+");
    default = null;
    example = "https://credentials.example.com";
    description = "OpenBao origin for `bao` in the shell (sign in with `bao login -method=oidc`). Unset leaves it out.";
  };

  config = lib.mkIf (cfg.address != null) {
    packages = [ pkgs.openbao ];
    env = {
      BAO_ADDR = cfg.address;
      BAO_DISABLE_REDIRECTS = "true";
    };
  };
}
