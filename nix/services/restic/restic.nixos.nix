{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.restic;

  # Database dumps are written here right before each run and removed again
  # afterwards, so they end up in the snapshot next to the job's paths.
  dumpDir = name: "/var/backup/restic-dumps/${name}";

  dumpCommand =
    name: db:
    "${lib.getExe config.services.ts1997.${db.driver}.dumpScript} ${
      lib.escapeShellArgs (
        [ db.name ] ++ map (table: "--exclude-table-data=${table}") db.excludeTableData
      )
    } > ${lib.escapeShellArg "${dumpDir name}/${db.name}.${db.driver}.sql"}";

  jobOptions = {
    options = {
      paths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Paths to include in the backup.";
      };

      exclude = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Restic exclude patterns.";
      };

      databases = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              driver = lib.mkOption {
                type = lib.types.enum [
                  "mysql"
                  "pgsql"
                ];
                description = "Database server the database lives on.";
              };
              name = lib.mkOption {
                type = lib.types.str;
                description = "Name of the database to dump.";
              };
              excludeTableData = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "rasters" ];
                description = "pgsql only: tables (pg_dump patterns) whose rows are left out of the dump. Their schema is still dumped, so a restore keeps the empty tables.";
              };
            };
          }
        );
        default = [ ];
        description = "Local databases to dump and include in the backup.";
      };

      timerConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = cfg.timerConfig;
        description = "systemd timer settings for this job.";
      };

      pruneOpts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = cfg.pruneOpts;
        description = "Arguments to `restic forget --prune` run after each backup.";
      };

      maxAgeHours = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Alert when the last successful backup is older than this. Required for monitored jobs that don't run on the default daily schedule (26 hours).";
      };
    };
  };
in
{
  options.services.ts1997.restic = {
    repositoryBase = lib.mkOption {
      type = lib.types.str;
      example = "s3:https://<account>.r2.cloudflarestorage.com/customer-backups/myhost";
      description = "Each job gets its own restic repository at <repositoryBase>/<job>.";
    };

    passwordFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime path to the file holding the restic repository password.";
    };

    environmentFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime path to an env file with the repository credentials (e.g. AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY).";
    };

    timerConfig = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        OnCalendar = "03:30";
        RandomizedDelaySec = "1h";
        Persistent = "true";
      };
      description = "Default systemd timer settings for all jobs.";
    };

    pruneOpts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
      description = "Default retention for all jobs.";
    };

    check = {
      timerConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          OnCalendar = "Sun 13:00";
          RandomizedDelaySec = "1h";
          Persistent = "true";
        };
        description = "When `restic check` runs on each repository (restic-check-<job>), away from the nightly backups.";
      };

      opts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "--read-data-subset=5%" ];
        description = "Arguments to `restic check`. The default also downloads and verifies a random 5 % of the data.";
      };

      maxAgeHours = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Alert when the last successful check is older than this. Required when monitored and `check.timerConfig` isn't the weekly default (8 days).";
      };
    };

    jobs = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule jobOptions);
      default = { };
      description = "Restic backup jobs, one repository per attribute name.";
    };
  };

  config = lib.mkIf (cfg.jobs != { }) {
    assertions = lib.concatLists (
      lib.mapAttrsToList (
        name: job:
        map (db: {
          assertion = config.services.ts1997.${db.driver}.enable;
          message = "services.ts1997.restic.jobs.${name}: database ${db.name} needs services.ts1997.${db.driver}.enable.";
        }) job.databases
        ++ map (db: {
          assertion = db.excludeTableData == [ ] || db.driver == "pgsql";
          message = "services.ts1997.restic.jobs.${name}: excludeTableData is only supported for pgsql (database ${db.name}).";
        }) job.databases
      ) cfg.jobs
    );

    services.restic.backups = lib.mapAttrs (
      name: job:
      let
        hasDumps = job.databases != [ ];
      in
      {
        repository = "${cfg.repositoryBase}/${name}";
        inherit (cfg) passwordFile environmentFile;
        inherit (job) exclude timerConfig pruneOpts;
        initialize = true;
        paths = job.paths ++ lib.optional hasDumps (dumpDir name);

        backupPrepareCommand = lib.mkIf hasDumps ''
          #!${pkgs.runtimeShell}
          set -euo pipefail
          rm -rf ${dumpDir name}
          install -d -m 0700 ${dumpDir name}
          ${lib.concatMapStringsSep "\n" (dumpCommand name) job.databases}
        '';

        backupCleanupCommand = lib.mkIf hasDumps ''
          #!${pkgs.runtimeShell}
          rm -rf ${dumpDir name}
        '';
      }
    ) cfg.jobs;

    systemd.services = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "restic-check-${name}" {
        description = "Check restic repository ${name}";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        # Same repository and cache as restic-backups-<job>.
        environment = {
          RESTIC_REPOSITORY = "${cfg.repositoryBase}/${name}";
          RESTIC_PASSWORD_FILE = cfg.passwordFile;
          RESTIC_CACHE_DIR = "/var/cache/restic-backups-${name}";
        };
        serviceConfig = {
          Type = "oneshot";
          EnvironmentFile = cfg.environmentFile;
          ExecStart = "${lib.getExe config.services.restic.backups.${name}.package} check --retry-lock 2h ${
            lib.replaceStrings [ "%" ] [ "%%" ] (lib.concatStringsSep " " cfg.check.opts)
          }";
          CacheDirectory = "restic-backups-${name}";
          CacheDirectoryMode = "0700";
          PrivateTmp = true;
        };
      }
    ) cfg.jobs;

    systemd.timers = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "restic-check-${name}" {
        wantedBy = [ "timers.target" ];
        inherit (cfg.check) timerConfig;
      }
    ) cfg.jobs;
  };
}
