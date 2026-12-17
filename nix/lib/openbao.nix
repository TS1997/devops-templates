let
  # Each project gets one build role, even when several hosts or environments declare it.
  projectsFrom =
    nixosConfigurations: extraProjects:
    let
      register =
        framework: projects: site:
        let
          project = site.openbao.project or null;
        in
        if project == null then
          projects
        else if projects ? ${project} && projects.${project} != framework then
          throw "Conflicting OpenBao frameworks for ${project}"
        else
          projects // { ${project} = framework; };

      collectHost =
        projects: host:
        let
          sites = host.config.services.ts1997.sites or { };
          collectFramework =
            known: framework:
            builtins.foldl' (register framework) known (builtins.attrValues sites.${framework});
        in
        builtins.foldl' collectFramework projects (builtins.attrNames sites);
    in
    builtins.foldl' collectHost extraProjects (builtins.attrValues nixosConfigurations);
in
{
  mkAccessPackages =
    {
      pkgs,
      domain,
      github,
      nixosConfigurations,
      extraProjects ? { },
      # Repository in the organization whose `deploy` environment may run openbao-apply from master.
      applyFrom ? null,
    }:
    let
      runtimeInputs = [
        pkgs.openbao
        pkgs.jq
      ];
      projects = projectsFrom nixosConfigurations extraProjects;
      access = import ./openbao-access.nix {
        inherit (pkgs) lib;
        inherit
          domain
          github
          projects
          applyFrom
          ;
      };
      # Public: contains only configuration, never values or credentials.
      manifest = pkgs.writeText "openbao-access.json" (builtins.toJSON access);
    in
    {
      # Run by an admin session or CI. Additive only: removed declarations keep their access until deleted by hand.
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
          m=$OPENBAO_MANIFEST

          ensure_mount() {
            local kind=$1 path=$2/ type=$3 mounts
            shift 3
            mounts=$(bao "$kind" list -format=json)
            if ! jq -e --arg p "$path" 'has($p)' <<< "$mounts" > /dev/null; then
              bao "$kind" enable -path="$path" "$@" "$type"
            elif ! jq -e --arg p "$path" --arg t "$type" '.[$p].type == $t' <<< "$mounts" > /dev/null; then
              echo "$path is mounted with another type; fix it by hand first." >&2
              exit 1
            fi
          }
          ensure_mount secrets kv kv -version=2
          ensure_mount auth oidc oidc
          ensure_mount auth github-actions jwt

          jq .kv "$m" | bao write kv/config -
          # The Dex client secret is only needed on the first run and after rotating it.
          if [[ -n ''${OPENBAO_OIDC_CLIENT_SECRET:-} ]]; then
            jq '.oidc.config + {oidc_client_secret: env.OPENBAO_OIDC_CLIENT_SECRET}' "$m" |
              bao write auth/oidc/config -
          elif ! bao read auth/oidc/config > /dev/null 2>&1; then
            echo 'First run: set OPENBAO_OIDC_CLIENT_SECRET to configure the OIDC login.' >&2
            exit 1
          fi
          jq .actions.config "$m" | bao write auth/github-actions/config -
          for name in $(jq -r '.policies | keys[]' "$m"); do
            jq --arg n "$name" '.policies[$n]' "$m" | bao policy write "$name" -
          done
          for name in $(jq -r '.oidc.roles | keys[]' "$m"); do
            jq --arg n "$name" '.oidc.roles[$n]' "$m" | bao write "auth/oidc/role/$name" -
          done
          for name in $(jq -r '.actions.roles | keys[]' "$m"); do
            jq --arg n "$name" '.actions.roles[$n]' "$m" | bao write "auth/github-actions/role/$name" -
          done
        '';
      };
    };
}
