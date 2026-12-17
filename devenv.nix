{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    (import ./nix/utils/util.nix {
      devenvRoot = config.env.DEVENV_ROOT;
      devenvState = config.env.DEVENV_STATE;
      devenvDotfile = config.env.DEVENV_DOTFILE;
      devenvProfile = config.env.DEVENV_PROFILE;
      devenvRuntime = config.env.DEVENV_RUNTIME;
      mysqlSocket = config.env.MYSQL_UNIX_PORT;
      pgsqlSocket = config.services.postgres.settings.unix_socket_directories;
      redisSocket = config.env.REDIS_UNIX_SOCKET;
    })
    ./nix/utils/app-urls.devenv.nix
    ./nix/utils/ci.devenv.nix
    ./nix/utils/openbao.devenv.nix
    ./nix/utils/secrets.devenv.nix
    ./nix/utils/backup-manager.devenv.nix
    ./nix/utils/search-replace-manager.devenv.nix
    ./nix/utils/trust-local-ca.devenv.nix
    ./nix/services/devenv.nix
    ./nix/app-services/devenv.nix
  ];

  config = {
    packages =
      (with pkgs; [
        git
        ripgrep
      ])
      ++ lib.optionals (pkgs.stdenv.hostPlatform.system != "aarch64-darwin") [ pkgs.wl-clipboard ];

    processes = {
      env-config.exec = ''
        for name in ${lib.concatStringsSep " " (lib.attrNames config.env)}; do
          echo "$name=''${!name-}"
        done
      '';
    };
  };
}
