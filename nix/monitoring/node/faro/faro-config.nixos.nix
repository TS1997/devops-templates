# Faro (browser error) receivers, shared by logs.nixos.nix and faro.nixos.nix. The browser side is @ts1997/error-tracking.
{
  lib,
  pkgs,
  applications,
}:
let
  alloyLabel =
    name:
    lib.concatStrings (
      map (char: if builtins.match "[A-Za-z0-9_]" char != null then char else "_") (
        lib.stringToCharacters name
      )
    );
in
rec {
  # One Faro receiver per site, so the application label comes from the vhost, not the browser.
  apps = lib.imap0 (index: app: app // { faroPort = 12400 + index; }) (
    lib.filter (app: app.frontend.enable) applications
  );

  receivers = pkgs.writeText "ts1997-faro-receivers.alloy" (
    lib.concatMapStrings (app: ''
      faro.receiver ${builtins.toJSON (alloyLabel app.name)} {
        extra_log_labels = {
          application = ${builtins.toJSON app.name},
          component   = "frontend",
          source      = "faro",
          // Empty: taken from the payload (exception, log, measurement or event).
          kind        = "",
        }

        server {
          listen_address           = "127.0.0.1"
          listen_port              = ${toString app.faroPort}
          max_allowed_payload_size = "1MiB"
        }

        // Never fetch URLs the browser names; that would let any visitor make the host send requests.
        sourcemaps {
          download = false
          ${lib.concatMapStrings (sourcemap: ''
            location {
              path                 = ${builtins.toJSON sourcemap.path}
              minified_path_prefix = ${builtins.toJSON sourcemap.urlPrefix}
            }
          '') app.frontend.sourcemaps}
        }

        output {
          logs = [loki.process.faro.receiver]
        }
      }
    '') apps
  );
}
