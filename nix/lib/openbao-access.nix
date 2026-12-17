{
  lib,
  domain,
  github,
  projects,
  applyFrom,
}:
let
  actionsIssuer = "https://token.actions.githubusercontent.com";
  address = "https://${domain}";
  templates = "TS1997/devops-templates";
  # Callers use the reusable workflows at @master, so that branch must stay protected.
  workflowRef = file: "${templates}/.github/workflows/${file}@refs/heads/master";
  read.capabilities = [ "read" ];
  upsert.capabilities = [
    "create"
    "update"
  ];

  # Each Actions role issues a short session with only its namesake policy.
  mkRole = name: audience: claims: {
    role_type = "jwt";
    user_claim = "repository_id";
    bound_audiences = [ audience ];
    bound_claims = claims;
    token_policies = [ name ];
    token_no_default_policy = true;
    token_ttl = "5m";
    token_explicit_max_ttl = "10m";
  };

  # Standalone projects bypass the site schema. Validate before building ACL paths.
  build =
    project: framework:
    let
      name = "app-${project}-build";
    in
    assert lib.assertMsg (
      builtins.match "[a-z0-9]+(-[a-z0-9]+)*" project != null
    ) "Invalid OpenBao project: ${project}";
    assert lib.assertMsg (
      builtins.match "[a-z]+" framework != null
    ) "Invalid workflow framework for ${project}";
    lib.nameValuePair name {
      policy.path = {
        "kv/data/shared/build-pipeline" = read;
        "kv/data/apps/${project}/build-pipeline" = read;
      };
      role = mkRole name "openbao-build" {
        repository = "${github.organization}/${project}";
        repository_owner_id = toString github.organizationId;
        # Any branch: pushers can already read these documents. Excludes pull_request, so forks never qualify.
        event_name = [
          "push"
          "workflow_dispatch"
        ];
        job_workflow_ref = workflowRef "${framework}-deploy.yml";
      };
    };
  builds = lib.mapAttrs' build projects;

  # Admin-equivalent: it can rewrite any policy. Only for a deploy job that already has root on the OpenBao host.
  apply = lib.optionalAttrs (applyFrom != null) {
    # Any master job in the `deploy` environment already holds the hosts' root SSH key, so no workflow pin.
    role = mkRole "openbao-apply" "openbao-apply" {
      repository = "${github.organization}/${applyFrom}";
      repository_owner_id = toString github.organizationId;
      ref = "refs/heads/master";
      environment = "deploy";
    };
    # Exactly what openbao-apply writes once the mounts exist; enabling mounts stays manual.
    policy.path = {
      "sys/mounts" = read;
      "sys/auth".capabilities = [
        "read"
        "sudo"
      ];
      "kv/config" = upsert;
      # The OIDC config holds the Dex client secret, so only an admin writes it.
      "auth/oidc/config" = read;
      "auth/oidc/role/*" = upsert;
      "auth/github-actions/config" = upsert;
      "auth/github-actions/role/*" = upsert;
      "sys/policies/acl/*" = upsert;
      "auth/token/revoke-self".capabilities = [ "update" ];
    };
  };
in
{
  inherit address;
  kv = {
    max_versions = 10;
    cas_required = true;
  };

  # Humans sign in through Dex (see the OpenBao NixOS module), which only admits the configured team.
  oidc = {
    config = {
      oidc_discovery_url = "${address}/dex";
      oidc_client_id = "openbao";
      default_role = "admin";
    };
    roles.admin = {
      role_type = "oidc";
      user_claim = "preferred_username";
      bound_audiences = [ "openbao" ];
      bound_claims.groups = [ "${github.organization}:${github.team}" ];
      oidc_scopes = [
        "profile"
        "groups"
      ];
      allowed_redirect_uris = [
        "${address}/ui/vault/auth/oidc/oidc/callback"
        "http://localhost:8250/oidc/callback"
      ];
      token_policies = [ "admin" ];
      token_ttl = "1h";
      token_max_ttl = "8h";
    };
  };

  actions = {
    config = {
      oidc_discovery_url = actionsIssuer;
      bound_issuer = actionsIssuer;
    };
    roles =
      lib.mapAttrs (_: build: build.role) builds
      // lib.optionalAttrs (apply ? role) { openbao-apply = apply.role; };
  };

  policies = {
    admin.path."*".capabilities = [
      "create"
      "read"
      "update"
      "patch"
      "delete"
      "list"
      "sudo"
    ];
  }
  // lib.mapAttrs (_: build: build.policy) builds
  // lib.optionalAttrs (apply ? policy) { openbao-apply = apply.policy; };
}
