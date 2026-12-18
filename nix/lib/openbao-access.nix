{
  lib,
  domain,
  github,
  applyFrom,
}:
let
  actionsIssuer = "https://token.actions.githubusercontent.com";
  address = "https://${domain}";
  read.capabilities = [ "read" ];
  list.capabilities = [ "list" ];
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

  # Any branch and workflow: pushers already control what CI runs. Excludes pull_request(_target), so forks never qualify.
  buildClaims = {
    repository_owner_id = toString github.organizationId;
    event_name = [
      "push"
      "workflow_dispatch"
    ];
  };

  # Any repository in the organization: only the shared build secrets.
  sharedBuild = {
    policy.path."kv/data/shared/build-pipeline" = read;
    role = mkRole "app-build" "openbao-build" buildClaims;
  };

  # openbao-apply instantiates this for every kv/apps/<repo>/ folder, replacing @REPO@.
  appBuild = {
    policy.path = {
      "kv/data/shared/build-pipeline" = read;
      "kv/data/apps/@REPO@/build-pipeline" = read;
    };
    role = mkRole "app-@REPO@-build" "openbao-build" (
      buildClaims // { repository = "${github.organization}/@REPO@"; }
    );
  };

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
      "kv/metadata/apps/".capabilities = [ "list" ];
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
      token_policies = [ "team" ];
      token_ttl = "720h";
      token_max_ttl = "720h";
    };
  };

  actions = {
    config = {
      oidc_discovery_url = actionsIssuer;
      bound_issuer = actionsIssuer;
    };
    roles = {
      app-build = sharedBuild.role;
    }
    // lib.optionalAttrs (apply ? role) { openbao-apply = apply.role; };
  };

  policies = {
    team.path = {
      "kv/*".capabilities = [
        "create"
        "read"
        "update"
        "patch"
        "delete"
        "list"
      ];
      "kv/config" = read;
      "sys/policies/acl" = list;
      "sys/policies/acl/*" = read;
      "sys/auth" = read;
      "sys/mounts" = read;
      "auth/*".capabilities = [
        "read"
        "list"
      ];
      "identity/*".capabilities = [
        "read"
        "list"
      ];
    };
    app-build = sharedBuild.policy;
  }
  // lib.optionalAttrs (apply ? policy) { openbao-apply = apply.policy; };

  inherit appBuild;
}
