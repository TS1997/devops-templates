---
description: Build secrets (OpenBao / SecretSpec / per-project age) in devops-templates and how projects, deploy repos and CI consume them.
applyTo: "nix/lib/**,nix/utils/secrets.devenv.nix,nix/utils/openbao.devenv.nix,.github/**,flake.nix,README.md"
---

# Secrets

devops-templates holds no secrets and no recipient roster. Team values live in OpenBao (Terraflake's credentials host); projects without OpenBao use their own age file; deploy repos (terraflake, kodifiera-deployments) own their age roster, break-glass `master.age` and agenix-rekey config.

## Build secrets (OpenBao / SecretSpec)

- `nix/utils/secrets.devenv.nix`: `services.ts1997.secrets.build.<NAME> = { description; shared ? false; required ? true; }` generates a SecretSpec manifest in the store (profile `build`). With `services.ts1997.openbao.{address,project}` each secret reads field `<NAME>` of `kv/shared/build-pipeline` (`shared = true`) or `kv/apps/<project>/build-pipeline`. `enterShell` (`lib.mkBefore`) evals `secretspec export`; failures only warn. `services.ts1997.secrets.provider` overrides every source (relative age/dotenv/file paths and `identity=`/`recipients-file=` are made relative to the project).
- Without OpenBao (personal/other teams' projects) prefer `services.ts1997.secrets.age.enable`: provider `age://secrets/build.age?recipients-file=secrets/build.recipients`. For an age provider with a roster but no `identity=`, `enterShell` appends `&identity=<key>` for the first `~/.ssh/*.pub` listed in the roster (skipped when `AGE_IDENTITY` is set). CI gets the key material from the repository secret `AGE_IDENTITY`. A write re-encrypts the whole blob to the current roster, so after roster changes one `secretspec set` re-encrypts everything.
- CI: `load-secrets` (in `outputs.ci`) logs in with the job's OIDC token as `app-<project>-build` (audience `openbao-build`), runs `secretspec export --format json`, masks every value, writes the variables to `$GITHUB_ENV`, revokes the session. Without OpenBao it uses `provider` (an age provider reads `AGE_IDENTITY`, the `devenv-setup` input `age-identity`), otherwise it fails. Errors in CI when OpenBao is used without `openbao.project`.
- Build roles (`nix/lib/openbao-access.nix`) bind only the repository, its owner ID and push/workflow_dispatch (no `job_workflow_ref`: pushers control what CI runs anyway, and the project's own workflows may load secrets too). Projects come from `openbao.project` on terraflake sites plus `extraProjects` (a list of repository names).
- Reusable workflows declare no job permissions (they inherit the caller's, which grants `id-token: write`), declare an optional `AGE_IDENTITY` secret and pass it to `devenv-setup` as `age-identity`. Callers pass secrets by name: `secrets: inherit` only works within one organization or enterprise, and the workflows live in the `TS1997` user account while callers are in `bravomedia`. A called workflow only sees secrets it declares.
- `services.ts1997.secrets.composer.registries.<host> = { user; password; shared ? false; enable ? true; }` declares the two secrets; the jq program `toEnv` combines all pairs into `COMPOSER_AUTH` and drops the pairs from the exported variables. `composer.auth.enable` → `composer.useSharedBuildSecrets` (packages.ts1997.com: `TS1997_COMPOSER_USER`/`_PASS`, packages.bravomedia.se: `BRAVO_COMPOSER_USER`/`_PASS`). `nodejs.auth.enable` → `BRAVO_NPM_TOKEN`, `TS1997_NPM_TOKEN` (shared), read by the committed `.npmrc`. Always pass `--reason` to SecretSpec: it refuses agent-detected sessions without one.
- `services.ts1997.openbao.address` must be `https://`. To test the loaders end to end, run a local OpenBao with a self-signed certificate and point `SSL_CERT_FILE` at it.
- SecretSpec's age provider can't read native post-quantum age keys (age ≥ 1.4 default) or passphrase-protected SSH keys; use SSH keys without passphrase or `age-keygen -pq=false`.

## Deploy repo helpers

- `nix/lib/mkTokenScripts.nixos.nix`: `tokens` decrypts one age JSON file (`tokensJsonAgeFilePath`) and writes no file. `tokens` prints `export VAR=<%q>` lines for `eval "$(tokens)"`; `tokens --github-env` emits `::add-mask::` per line and appends heredoc entries to `$GITHUB_ENV`. `add-ssh-key` with `sshKeyAgeFilePath`. Don't put `tokens` in a shell's packages: run by store path, so nobody prints secrets to the terminal by habit. Recipients and identity selection live in the deploy repo (terraflake `secrets/master-identity.nix`, `secrets/select-age-identity.nix`).
- `.github/actions/flake-setup`: input `ci-age-key` is the deploy repo's own CI identity; it runs the repo's `ci-secrets` with `$CI_AGE_KEY_FILE`.
- `nix/lib/mkInfraScripts.nixos.nix`: `infra-sync`, `infra-check`, `ssh-host` for deploy repos (no tofu wrapper; they run `tofu -chdir=tofuDir`, which must be initialized). Credentials come from the environment (no credentials file). Nix never reads tofu state; the non-sensitive root output `nix` is rendered (`nix-instantiate` + `nixfmt`) into a committed `infrastructure.nix`. `infra-sync` renders from `tofu plan` (`output_changes.<name>.after`), so it is committed with the tf change before the apply, and fails on `after_unknown` paths (new server IP). `infra-check --plan FILE` (CI plan job; warns on unknowns) and `infra-check` (applied output, deploy job). Plan files hold secrets: temp dir only, and only the output leaves `jq`. Refuses sensitive outputs. Deploy tooling (deploy-rs, nixos-anywhere) stays in the deploy repo.

## Gotchas

- `devenv.yaml` must point at `github:ts1997/devops-templates`, not a local path, before committing. Then `devenv update templates`.
- If devops-templates is private, the project's `.envrc` needs the GitHub token block (`gh auth token` → `NIX_CONFIG extra-access-tokens`) before `use devenv`, as in terraflake. `devenv-setup` uses `github.token` for Nix, which can't fetch a private devops-templates from another repo.
- `laravel-publish-types.yml` publishes with `BRAVO_NPM_TOKEN` through the committed `resources/types/.npmrc`. npm only reads the `.npmrc` of the package it runs in, not the root one.
- Projects whose own workflows don't use devenv-setup (e.g. falkopingsmejeri-api `tests.yml`) don't get the secrets.
- `nixpkgs` here is `cachix/devenv-nixpkgs/rolling`, which has no `lib.nixosSystem` or `nixos/`.
- devenv git-hooks now installs via prek. A leftover `.git/hooks/pre-commit.legacy` from pre-commit makes hooks run twice with a "migration mode" warning, so delete it.
