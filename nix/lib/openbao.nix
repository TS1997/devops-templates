{
  mkAccessPackages =
    {
      pkgs,
      domain,
      github,
      # Repository in the organization whose `deploy` environment may run openbao-apply from master.
      applyFrom ? null,
    }:
    let
      inherit (pkgs) lib;
      runtimeInputs = [
        pkgs.openbao
        pkgs.jq
      ];
      access = import ./openbao-access.nix {
        inherit lib;
        inherit
          domain
          github
          applyFrom
          ;
      };
      # Public: contains only configuration, never values or credentials.
      manifest = pkgs.writeText "openbao-access.json" (builtins.toJSON access);
    in
    {
      # Run with a root token or by CI. Additive only: removed declarations keep their access until deleted by hand.
      openbao-apply = pkgs.writeShellApplication {
        name = "openbao-apply";
        inherit runtimeInputs;
        passthru = { inherit manifest; };
        runtimeEnv = {
          OPENBAO_MANIFEST = manifest;
          BAO_DISABLE_REDIRECTS = "true";
        };
        text = ''
          set +x
          unset BAO_AGENT_ADDR VAULT_AGENT_ADDR BAO_NAMESPACE VAULT_NAMESPACE
          # Override only to rehearse against an isolated instance.
          export BAO_ADDR=''${BAO_ADDR:-${access.address}}
          manifest=$OPENBAO_MANIFEST

          ensure_mount() {
            local kind=$1 path=$2/ type=$3 mounts
            shift 3
            mounts=$(bao "$kind" list -format=json)
            if ! jq -e --arg path "$path" 'has($path)' <<< "$mounts" > /dev/null; then
              bao "$kind" enable -path="$path" "$@" "$type"
            elif ! jq -e --arg path "$path" --arg type "$type" '.[$path].type == $type' <<< "$mounts" > /dev/null; then
              echo "$path is mounted with another type; fix it by hand first." >&2
              exit 1
            fi
          }
          ensure_mount secrets kv kv -version=2
          ensure_mount auth oidc oidc
          ensure_mount auth github-actions jwt

          jq .kv "$manifest" | bao write kv/config -
          # The Dex client secret is only needed on the first run and after rotating it.
          if [[ -n ''${OPENBAO_OIDC_CLIENT_SECRET:-} ]]; then
            jq '.oidc.config + {oidc_client_secret: env.OPENBAO_OIDC_CLIENT_SECRET}' "$manifest" |
              bao write auth/oidc/config -
          elif ! bao read auth/oidc/config > /dev/null 2>&1; then
            echo 'First run: set OPENBAO_OIDC_CLIENT_SECRET to configure the OIDC login.' >&2
            exit 1
          fi
          jq .actions.config "$manifest" | bao write auth/github-actions/config -
          for name in $(jq -r '.policies | keys[]' "$manifest"); do
            jq --arg name "$name" '.policies[$name]' "$manifest" | bao policy write "$name" -
          done
          for name in $(jq -r '.oidc.roles | keys[]' "$manifest"); do
            jq --arg name "$name" '.oidc.roles[$name]' "$manifest" | bao write "auth/oidc/role/$name" -
          done
          for name in $(jq -r '.actions.roles | keys[]' "$manifest"); do
            jq --arg name "$name" '.actions.roles[$name]' "$manifest" | bao write "auth/github-actions/role/$name" -
          done

          # Each kv/apps/<repo>/ folder is the registration: its repository gets app-<repo>-build.
          apps=$(bao list -format=json kv/metadata/apps) || apps='[]'
          for repo in $(jq -r '.[] | select(endswith("/")) | rtrimstr("/")' <<< "$apps"); do
            if [[ ! $repo =~ ^[a-z0-9][a-z0-9_.-]*$ ]]; then
              echo "Skipping kv/apps/$repo/: not a lowercase GitHub repository name." >&2
              continue
            fi
            app=$(jq --arg repo "$repo" '.appBuild | tojson | gsub("@REPO@"; $repo) | fromjson' "$manifest")
            jq .policy <<< "$app" | bao policy write "app-$repo-build" -
            jq .role <<< "$app" | bao write "auth/github-actions/role/app-$repo-build" -
          done
        '';
      };
    };
}
