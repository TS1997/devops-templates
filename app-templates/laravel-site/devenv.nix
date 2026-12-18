let
  siteName = "{{SITE_NAME}}";
  siteSlug = "{{SITE_SLUG}}"; # No hyphens or underscores please
in
{
  config = {
    services.ts1997.laravelSite = {
      enable = true;
      openbao.address = "https://credentials.bravomedia.se";
      appName = siteName;
      domain = "${siteSlug}.local";
      database = {
        name = siteSlug;
      };

      env = {
        APP_KEY = "{{APP_KEY}}";
      };
    };
  };
}
