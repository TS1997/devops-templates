{ lib, ... }:
{
  options = {
    pools = lib.mkOption {
      # Use lib.types.submodule here instead of util.submodule to avoid circular dependency
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            imports = [ ./phpfpm-pool-options.nixos.nix ];

            options.errorLog = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "/var/log/php-fpm/${name}-error.log";
              description = "File the pool's PHP errors are logged to.";
            };
          }
        )
      );
    };
  };
}
