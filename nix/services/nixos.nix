{
  imports = [
    ./nginx/nginx.nixos.nix
    ./phpfpm/phpfpm.nixos.nix
    ./mysql/mysql.nixos.nix
    ./pgsql/pgsql.nixos.nix
    ./redis/redis.nixos.nix
    ./opensearch/opensearch.nixos.nix
    ./gunicorn/gunicorn.nixos.nix
    ./restic/restic.nixos.nix
    ./openbao/openbao.nixos.nix
    ./fail2ban/fail2ban.nixos.nix
  ];
}
