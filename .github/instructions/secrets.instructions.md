---
description: Shared (common) secrets in devops-templates and how projects, terraflake and CI consume them.
applyTo: "secrets/**,nix/lib/**,nix/pkgs/**,nix/utils/tokens.devenv.nix,.github/**,flake.nix,README.md"
---

# Shared secrets

## Layout

- `secrets/build-pipeline/tokens.json.age`: one age-encrypted JSON object with all common secrets, e.g. `composer_auth` (Composer `http-basic` for packages.bravomedia.se).
- `nix/lib/master-identity.nix`: the recipients, i.e. `people` (ssh pubkeys), `masterPubkey`, `ciPubkey` (same key as terraflake `secrets/ci-identity.pub`, private key = GitHub secret `CI_AGE_KEY`). `extraEncryptionPubkeys = people` there deliberately leaves CI out; CI is added only in `agenix-rekey.nix`.
- `nix/lib/agenix-rekey.nix`: `agenix-rekey.configure` with a plain-attrset node `devSecrets` (exported as flake output `agenix-rekey`; `nix flake check` warns "unknown flake output", harmless).
- `nix/lib/devshell.nix`: dev shell (`.envrc` = `use flake`) with `age`, the agenix-rekey CLI `agenix` and `select-age-identity`, which sets `AGE_IDENTITY` (an ssh key that is a recipient).
- `nix/lib/nixos.nix` (flake `lib`): exposes `mkTokenScripts`, `mkInfraScripts`, `masterIdentity`, `sharedTokensFile`.
- `nix/lib/mkInfraScripts.nixos.nix`: `infra-sync`, `infra-check`, `ssh-host` for deploy repos (no tofu wrapper; they run `tofu -chdir=tofuDir`, which must be initialized). Credentials come from the environment (no credentials file). Nix never reads tofu state; the non-sensitive root output `nix` is rendered (`nix-instantiate` + `nixfmt`) into a committed `infrastructure.nix`. `infra-sync` renders from `tofu plan` (`output_changes.<name>.after`), so it is committed with the tf change before the apply, and fails on `after_unknown` paths (new server IP). `infra-check --plan FILE` (CI plan job; warns on unknowns) and `infra-check` (applied output, deploy job). Plan files hold secrets: temp dir only, and only the output leaves `jq`. Refuses sensitive outputs. Deploy tooling (deploy-rs, nixos-anywhere) stays in the deploy repo.
- `nix/lib/mkTokenScripts.nixos.nix`: `tokens` decrypts and deep-merges (`jq -s '.[0] * .[1]'`; `extraTokensJsonAgeFilePaths` first, so the main file wins) and writes no file. `tokens` prints `export VAR=<%q>` lines for `eval "$(tokens)"`; `tokens --github-env` emits `::add-mask::` per line and appends heredoc entries to `$GITHUB_ENV`. Don't put `tokens` in a shell's packages: run by store path, so nobody prints secrets to the terminal by habit.
- `nix/utils/tokens.devenv.nix`: devenv option `services.ts1997.tokens.variables = [ "json_key:ENV_VAR" ]`. `enterShell` (`lib.mkBefore`) evals the exports, and in GitHub Actions masks them (verified: devenv passes enterShell stdout through `devenv shell -- cmd`). Refresh with `direnv reload`.

## Workflow (run in this repo's dev shell)

- `agenix edit secrets/build-pipeline/tokens.json.age`, `agenix view …`, then commit and push. Editing already encrypts to every recipient.
- After changing `people` or `ciPubkey`, run `agenix update-masterkeys`.
- Never run `agenix rekey` here. There are no hosts and CI is a direct recipient. The plain-attrset node lacks `storageMode`/`hostPubkey`, so `rekey` errors with `attribute 'storageMode' missing`. Rekey is only for NixOS hosts (terraflake).
- Check a change without printing values: `agenix view secrets/build-pipeline/tokens.json.age | grep -v '^Collecting\|^Age identity' | jq -c '[paths(scalars)|join(".")]'`. The dev shell hook prints `Age identity: …` on stdout, which breaks a plain `| jq`. Use `grep -ac '^-> ' file.age` to count recipients (currently 6: 4 people + master + CI).

## Consumers

- **Project (devenv)**: set `services.ts1997.tokens.variables = [ "composer_auth:COMPOSER_AUTH" ];`. Use top-level JSON keys only, because a dotted path would split `packages.bravomedia.se`.
  - App options wrap this: `composer.auth.enable` (app-options, laravelPackage) → `COMPOSER_AUTH`, `nodejs.auth.enable` (nodejs options) → `bravo_npm_token:BRAVO_NPM_TOKEN` and `ts1997_npm_token:TS1997_NPM_TOKEN` (npmregistry.ts1997.com, scope `@ts1997`), read by the committed template `.npmrc` as `${BRAVO_NPM_TOKEN}` / `${TS1997_NPM_TOKEN}` (npm 10 doesn't support the `${VAR?}` form). Composer auth defaults on for Laravel site/package and WordPress; npm auth on for Laravel site/package, off for WordPress.
  - Project-only secrets: `services.ts1997.tokens.projectFile = "secrets/tokens.json.age"` (relative to `$DEVENV_ROOT`, read from the working tree, merged over the shared file so it wins). `tokens-edit` creates/edits it and encrypts to the same recipients as the shared file (people + master + CI); re-run and save to pick up recipient changes. Used by weland-configurators for `fontawesome_package_token`.
  - `devenv.yaml` must point at `github:ts1997/devops-templates`, not a local path, before committing. Then `devenv update templates`.
  - If devops-templates is private, the project's `.envrc` needs the GitHub token block (`gh auth token` → `NIX_CONFIG extra-access-tokens`) before `use devenv`, as in terraflake. It can't live here, because the token is needed to fetch this repo.
- **terraflake**: `extraTokensJsonAgeFilePaths = [ devops-templates.lib.sharedTokensFile ]` (devshell.nix and secrets/ci.nix). Its `flake.lock` must point at a devops-templates rev that has this option (≥ b775eb9), so after pushing here run `nix flake update devops-templates` there.
- **CI**: `.github/actions/devenv-setup` takes input `age-key`. It doesn't enter the dev shell: it builds `outputs.ci` (`nix/utils/ci.devenv.nix`, which the tokens module adds `tokens` to) and runs `DEVENV_ROOT=$PWD tokens --github-env` once with a temporary key file. `flake-setup` (deploy repos) runs the repo's `ci-secrets`, which calls `tokens --github-env`.
  - The workflows `laravel-deploy.yml`, `wordpress-deploy.yml` and `laravel-publish-types.yml` require secret `CI_AGE_KEY`. Callers pass `secrets: inherit`. There is no `AUTH_JSON` secret: `COMPOSER_AUTH` comes from the shared `composer_auth`. A host missing from it goes in the project's `projectFile` under `composer_auth`.
  - `laravel-publish-types.yml` publishes with `BRAVO_NPM_TOKEN` through the committed `resources/types/.npmrc`. npm only reads the `.npmrc` of the package it runs in, not the root one.
  - Composite actions can't read `secrets`, so the key must be passed in from the workflow.
  - `devenv-setup` uses `github.token` for Nix, which can't fetch a private devops-templates from another repo.
  - Projects whose own workflows don't use devenv (e.g. falkopingsmejeri-api `tests.yml`) don't get the secrets.

## Gotchas

- `nixpkgs` here is `cachix/devenv-nixpkgs/rolling`, which has no `lib.nixosSystem` or `nixos/`. That's why the agenix-rekey node is a plain attrset.
- Paths in `nix/lib/*` are relative to that folder (`../../secrets`, `../pkgs`).
- devenv git-hooks now installs via prek. A leftover `.git/hooks/pre-commit.legacy` from pre-commit makes hooks run twice with a "migration mode" warning, so delete it.
- Security: `CI_AGE_KEY` is shared with terraflake. Anyone who can edit a workflow in a repo with this secret can also decrypt terraflake's CI-rekeyed tofu tokens.
