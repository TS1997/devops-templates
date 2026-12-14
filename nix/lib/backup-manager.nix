{ pkgs, lib }:
let
  pullBackup = pkgs.writeShellApplication {
    name = "pull-backup";
    runtimeInputs = [
      pkgs.openssh
      pkgs.gnutar
    ];
    text = ''
      db_only=
      if [[ "''${1:-}" == --db-only ]]; then
        db_only=1
        shift
      fi
      if (( $# < 2 || $# > 4 )); then
        echo "Usage: pull-backup [--db-only] HOST SITENAME [ENV=production] [SNAPSHOT=latest]" >&2
        exit 1
      fi

      host="$1"
      site_name="$2"
      env="''${3:-production}"
      snapshot="''${4:-latest}"
      database_dump_dir="/var/backup/restic-dumps/$site_name"

      if [[ -n "$db_only" ]]; then
        path="$database_dump_dir"
      else
        path=/
      fi

      backups="$PWD/backups"
      out="$backups/$env/$snapshot"
      if [[ -n "$(ls -A "$out" 2>/dev/null)" ]]; then
        echo "$out already exists; remove it to pull again." >&2
        exit 1
      fi
      mkdir -p "$out"
      # Keep pulled backups out of git.
      [[ -f "$backups/.gitignore" ]] || echo '*' > "$backups/.gitignore"

      # restic-<siteName> is the root-only wrapper NixOS installs for the
      # site's backup job.
      printf -v remote_command '%q ' "restic-$site_name" dump --archive tar "$snapshot" "$path"
      echo "Pulling $path from snapshot $snapshot of $site_name from root@$host into $out ..." >&2
      # shellcheck disable=SC2029 # $remote_command is quoted above for the remote shell
      if ! ssh "root@$host" "$remote_command" | tar -x -C "$out"; then
        rm -rf "$out"
        exit 1
      fi
      echo "Done. Database dumps are in $out$database_dump_dir/." >&2
    '';
  };

  pullDb = pkgs.writeShellApplication {
    name = "pull-db";
    runtimeInputs = [
      pkgs.openssh
      pkgs.gnutar
      pkgs.gzip
    ];
    text = ''
      if (( $# < 2 || $# > 3 )); then
        echo "Usage: pull-db [USER@]HOST SITENAME [ENV=production]" >&2
        exit 1
      fi

      destination="$1"
      site_name="$2"
      env="''${3:-production}"
      if [[ "$destination" != *@* ]]; then
        destination="root@$destination"
      fi
      user="''${destination%%@*}"

      backups="$PWD/backups"
      out="$backups/$env/dump-$(date -u +%Y%m%d%H%M%S)"
      mkdir -p "$out"
      # Keep pulled dumps out of git.
      [[ -f "$backups/.gitignore" ]] || echo '*' > "$backups/.gitignore"

      # db-dump-<siteName> is installed for each site with a database. Root
      # runs it directly, the site's user through its sudo rule.
      if [[ "$user" == root ]]; then
        printf -v remote_command '%q' "db-dump-$site_name"
      else
        # The sudo rule names the store path; sudo rejects the /run/current-system symlink.
        # shellcheck disable=SC2016 # expanded by the remote shell
        printf -v remote_command 'sudo -n "$(readlink -f "$(command -v %q)")"' "db-dump-$site_name"
      fi
      echo "Dumping the databases of $site_name on $destination into $out ..." >&2
      # shellcheck disable=SC2029 # $remote_command is quoted above for the remote shell
      if ! ssh "$destination" "$remote_command" | tar -xz -C "$out"; then
        rm -rf "$out"
        if [[ "$user" != root ]]; then
          echo "If sudo refused: $user must be the site's user on the server, and the server must run a config with the db-dump-$site_name sudo rule." >&2
        fi
        exit 1
      fi
      echo "Done. Database dumps are in $out/." >&2
    '';
  };

  # Bash that looks up $env in the devenv hosts option and sets $host and
  # $site_name. Changes to the devenv root, so pulls land in its backups/.
  resolveHost =
    {
      devenvRoot,
      hostsAttr,
      fallback,
    }:
    ''
      cd ${lib.escapeShellArg devenvRoot}
      hosts="$(devenv eval ${lib.escapeShellArg hostsAttr} | jq -c '.[]')"
      if ! jq -e --arg env "$env" 'has($env)' <<<"$hosts" >/dev/null; then
        echo "${hostsAttr} has no $env; use ${fallback} HOST SITENAME for other hosts." >&2
        exit 1
      fi
      host="$(jq -r --arg env "$env" '.[$env].host' <<<"$hosts")"
      site_name="$(jq -r --arg env "$env" '.[$env].siteName' <<<"$hosts")"
    '';
in
{
  inherit pullBackup pullDb;

  mkPullAppBackup =
    {
      devenvRoot,
      hostsAttr,
    }:
    pkgs.writeShellApplication {
      name = "pull-app-backup";
      runtimeInputs = [ pkgs.jq ];
      text = ''
        flags=()
        if [[ "''${1:-}" == --db-only ]]; then
          flags=(--db-only)
          shift
        fi
        if (( $# > 2 )); then
          echo "Usage: pull-app-backup [--db-only] [ENV=production] [SNAPSHOT=latest]" >&2
          exit 1
        fi
        env="''${1:-production}"
        snapshot="''${2:-latest}"

        ${resolveHost {
          inherit devenvRoot hostsAttr;
          fallback = "pull-backup";
        }}
        exec ${lib.getExe pullBackup} "''${flags[@]}" "$host" "$site_name" "$env" "$snapshot"
      '';
    };

  mkPullAppDb =
    {
      devenvRoot,
      hostsAttr,
    }:
    pkgs.writeShellApplication {
      name = "pull-app-db";
      runtimeInputs = [ pkgs.jq ];
      text = ''
        if (( $# > 1 )); then
          echo "Usage: pull-app-db [ENV=production]" >&2
          exit 1
        fi
        env="''${1:-production}"

        ${resolveHost {
          inherit devenvRoot hostsAttr;
          fallback = "pull-db";
        }}
        user="$(jq -r --arg env "$env" '.[$env].user' <<<"$hosts")"
        exec ${lib.getExe pullDb} "$user@$host" "$site_name" "$env"
      '';
    };
}
