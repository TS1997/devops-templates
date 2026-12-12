{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.monitoring.node;
  apps = lib.filter (app: app.directory != null) cfg.applications;
  file = "${cfg.textfileDirectory}/disk-usage.prom";

  # Per application: total size and inodes, `releases` as one entry (release names change on every deploy),
  # and every directory holding at least 5 % of the application (at most 20), skipping pass-through
  # levels where a single subdirectory holds almost everything.
  directories = pkgs.writeText "ts1997-disk-usage.awk" ''
    BEGIN { FS = "\t" }
    { size[$2] = $1 }

    function label(value) {
      gsub(/\\/, "\\\\", value)
      gsub(/"/, "\\\"", value)
      gsub(/\n/, "\\n", value)
      return value
    }

    function directory(path, bytes) {
      printf "ts1997_application_directory_bytes{application=\"%s\",path=\"%s\"} %s\n", label(app), label(path), bytes
    }

    END {
      total = size[root]
      if (total == "") exit
      printf "ts1997_application_disk_bytes{application=\"%s\"} %s\n", label(app), total
      if (inodes != "") printf "ts1997_application_disk_inodes{application=\"%s\"} %s\n", label(app), inodes

      releases = root "/releases"
      if (releases in size) directory("releases", size[releases])

      for (path in size) {
        if (path == root || path == releases || index(path, releases "/") == 1) continue
        if (size[path] >= 0.05 * total) candidate[path] = size[path]
      }
      for (path in candidate) {
        keep = 1
        for (other in candidate)
          if (index(other, path "/") == 1 && index(substr(other, length(path) + 2), "/") == 0 \
              && candidate[other] >= 0.95 * candidate[path]) { keep = 0; break }
        if (keep) largest[path] = candidate[path]
      }
      for (n = 0; n < 20; n++) {
        best = ""
        for (path in largest) if (best == "" || largest[path] + 0 > largest[best] + 0) best = path
        if (best == "") break
        directory(substr(best, length(root) + 2), largest[best])
        delete largest[best]
      }
    }
  '';

  script = pkgs.writeShellScript "ts1997-disk-usage" ''
    set -uo pipefail
    tmp=$(mktemp -p ${cfg.textfileDirectory} .disk-usage.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    status_lines=()
    complete=1

    # Only complete scans are published; files vanishing mid-scan (deploys) make it partial.
    measure() {
      local app=$1 dir=$2 inodes sizes status=ok
      if [[ ! -d $dir ]]; then
        status=missing
      elif inodes=$(du -sx --inodes "$dir" 2>/dev/null) && sizes=$(du -x --block-size=1 --max-depth=6 "$dir" 2>/dev/null); then
        awk -v app="$app" -v root="$dir" -v inodes="''${inodes%%$'\t'*}" -f ${directories} <<<"$sizes"
      else
        status=partial
      fi
      [[ $status == ok ]] || complete=0
      status_lines+=("ts1997_application_disk_scan_status{application=\"$app\",status=\"$status\"} 1")
    }

    {
      echo "# HELP ts1997_application_disk_bytes Size of the application directory."
      echo "# TYPE ts1997_application_disk_bytes gauge"
      echo "# HELP ts1997_application_disk_inodes Number of inodes in the application directory."
      echo "# TYPE ts1997_application_disk_inodes gauge"
      echo "# HELP ts1997_application_directory_bytes Largest directories of the application, relative to it."
      echo "# TYPE ts1997_application_directory_bytes gauge"
      ${lib.concatMapStrings (app: ''
        measure ${lib.escapeShellArg app.name} ${lib.escapeShellArg app.directory}
      '') apps}
      echo "# HELP ts1997_application_disk_scan_status Whether the application directory was scanned completely (ok, partial or missing)."
      echo "# TYPE ts1997_application_disk_scan_status gauge"
      printf '%s\n' "''${status_lines[@]}"
      last_success=$(date +%s)
      ((complete)) || last_success=$(sed -n 's/^ts1997_disk_usage_last_success_timestamp_seconds //p' ${file} 2>/dev/null)
      if [[ -n $last_success ]]; then
        echo "# HELP ts1997_disk_usage_last_success_timestamp_seconds When all application directories were last scanned completely."
        echo "# TYPE ts1997_disk_usage_last_success_timestamp_seconds gauge"
        echo "ts1997_disk_usage_last_success_timestamp_seconds $last_success"
      fi
    } > "$tmp"
    chmod 0644 "$tmp"
    mv "$tmp" ${file}
    trap - EXIT
  '';
in
{
  config = lib.mkIf (cfg.enable && apps != [ ]) {
    systemd.services.ts1997-disk-usage = {
      description = "Measure disk usage per application for monitoring";
      path = [
        pkgs.coreutils
        pkgs.gawk
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = script;
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.ts1997-disk-usage = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "10min";
        OnUnitActiveSec = "6h";
        RandomizedDelaySec = "10min";
      };
    };
  };
}
