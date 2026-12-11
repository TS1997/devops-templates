{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.server;
  enabled = cfg.enable && cfg.logs.enable;
  port = 3100;
  dataDir = config.services.loki.dataDir;
  htpasswd = "/run/ts1997-loki/htpasswd";
in
{
  config = lib.mkIf enabled {
    services.loki = {
      enable = true;
      configuration = {
        auth_enabled = false;
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = port;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = 9096;
          log_level = "warn";
        };
        common = {
          path_prefix = dataDir;
          replication_factor = 1;
          # Advertised to the other components; gRPC only listens on loopback.
          instance_addr = "127.0.0.1";
          ring.kvstore.store = "inmemory";
          storage.filesystem = {
            chunks_directory = "${dataDir}/chunks";
            rules_directory = "${dataDir}/rules";
          };
        };
        frontend.address = "127.0.0.1";
        schema_config.configs = [
          {
            from = "2026-12-01";
            store = "tsdb";
            object_store = "filesystem";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];
        limits_config = {
          retention_period = cfg.logs.retention;
          reject_old_samples = true;
          reject_old_samples_max_age = "168h";
          allow_structured_metadata = true;
          # Logs Drilldown
          volume_enabled = true;
        };
        pattern_ingester.enabled = true;
        compactor = {
          working_directory = "${dataDir}/compactor";
          retention_enabled = true;
          delete_request_store = "filesystem";
        };
        analytics.reporting_enabled = false;
      };
    };

    # The hosts' Alloy agents push through nginx (TLS, basic auth); everything else stays local.
    systemd.services.ts1997-loki-htpasswd = {
      description = "Password file for Loki pushes";
      requiredBy = [ "nginx.service" ];
      before = [ "nginx.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        RuntimeDirectory = "ts1997-loki";
        RuntimeDirectoryPreserve = true;
        LoadCredential = [ "password:${cfg.logs.passwordFile}" ];
      };
      script = ''
        hash=$(${lib.getExe pkgs.openssl} passwd -6 -stdin < "$CREDENTIALS_DIRECTORY/password")
        install -m 0640 -g ${config.services.nginx.group} /dev/null ${htpasswd}
        echo "alloy:$hash" > ${htpasswd}
      '';
    };

    services.nginx.virtualHosts.${cfg.domain}.locations."= /loki/api/v1/push" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      basicAuthFile = htpasswd;
      extraConfig = ''
        client_max_body_size 20m;
      '';
    };

    services.grafana.provision.datasources.settings.datasources = [
      {
        name = "Loki";
        type = "loki";
        uid = "loki";
        url = "http://127.0.0.1:${toString port}";
        editable = false;
        jsonData.maxLines = 1000;
      }
    ];
  };
}
