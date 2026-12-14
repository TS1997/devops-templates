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
