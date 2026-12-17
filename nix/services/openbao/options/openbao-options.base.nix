{
  lib,
  pkgs,
  ...
}:
{
  options = {
    enable = lib.mkEnableOption "OpenBao secrets manager behind nginx";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.openbao;
      description = "The OpenBao package to use.";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      example = "vault.example.com";
      description = "Public domain nginx serves OpenBao on, with an ACME certificate.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8200;
      description = "Local HTTP port OpenBao listens on (127.0.0.1 only).";
    };

    ui = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to serve the OpenBao web UI.";
    };

    backup = lib.mkEnableOption ''
      Nightly restic backups of OpenBao's data, with services.ts1997.restic configured.
      OpenBao stops for a few seconds per run. Restoring also needs the autoUnseal key'';

    github = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            organization = lib.mkOption {
              type = lib.types.str;
              example = "my-org";
            };
            organizationId = lib.mkOption {
              type = lib.types.ints.positive;
              description = "Numeric organization ID, required by the CI roles.";
            };
            team = lib.mkOption {
              type = lib.types.str;
              example = "owners";
              description = "Slug of the team whose members may sign in, with full access.";
            };
            environmentFile = lib.mkOption {
              type = lib.types.str;
              description = "Runtime path to a file setting GITHUB_CLIENT_ID, GITHUB_CLIENT_SECRET (a GitHub OAuth app) and OPENBAO_OIDC_CLIENT_SECRET.";
            };
          };
        }
      );
      default = null;
      description = "GitHub single sign-on through Dex at https://<domain>/dex.";
    };

    autoUnseal = {
      keyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "/run/agenix/openbao-unseal-key";
        description = ''
          File with a 32-byte AES key (raw, 64 hex chars or base64) for OpenBao's static seal,
          so it unseals itself on start. Anyone who can read this file and the data dir can
          decrypt everything. `null` uses Shamir keys and manual `bao operator unseal`.
        '';
      };

      keyId = lib.mkOption {
        type = lib.types.str;
        default = "1";
        description = "Permanent identifier of the key in `keyFile`; change it whenever the key changes.";
      };
    };
  };
}
