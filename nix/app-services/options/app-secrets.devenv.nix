{ lib, ... }:
{
  options = {
    openbao = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.anything;
      default = { };
      example = {
        address = "https://credentials.bravomedia.se";
        repository = "my-repo";
      };
      description = "Passed to services.ts1997.openbao.";
    };

    secrets = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.anything;
      default = { };
      example = {
        build.FONTAWESOME_TOKEN.description = "Font Awesome npm token";
      };
      description = "Passed to services.ts1997.secrets.";
    };
  };
}
