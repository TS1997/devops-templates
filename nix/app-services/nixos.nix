{ config, lib, ... }:
{
  imports = [
    ./laravel/laravel-sites.nixos.nix
    ./static/static-sites.nixos.nix
    ./symfony/symfony-sites.nixos.nix
    ./wordpress/wordpress-sites.nixos.nix
    ./app-resource-slices.nixos.nix
  ];

  options.services.ts1997.sites = lib.mkOption {
    type = lib.types.attrsOf (lib.types.attrsOf lib.types.raw);
    readOnly = true;
    internal = true;
    description = "Enabled sites of every app service, by framework.";
  };

  config.services.ts1997.sites =
    lib.mapAttrs (_: sites: lib.filterAttrs (_: site: site.enable) sites)
      {
        laravel = config.services.ts1997.laravelSites;
        wordpress = config.services.ts1997.wordpressSites;
        symfony = config.services.ts1997.symfonySites;
        static = config.services.ts1997.staticSites;
      };
}
