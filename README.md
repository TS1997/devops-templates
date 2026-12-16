# Flake Templates

## Usage

To create a new project in the directory `new-project` from the WordPress template:

```sh
mkdir new-project
cd new-project
nix flake init --refresh --template "github:ts1997/devops-templates?ref=master#wp-flake"
```

To create a Braavos base WordPress project:

```sh
mkdir new-project
cd new-project
nix flake init --refresh --template "github:ts1997/devops-templates?ref=master#wp-base"
```

To create a new Laravel site:

```sh
nix run "github:ts1997/devops-templates?ref=master#laravel-site"
```

To create a new Laravel package:

```sh
nix run "github:ts1997/devops-templates?ref=master#laravel-package"
```

## Atomic deploys

Enabled by default for `laravelSites`/`wordpressSites`/`staticSites`/`symfonySites` entries (`releases.enable = false` deploys in place). The deploy workflows notice `~/releases` on the server and then:

1. rsync the build to `~/releases/<timestamp>-<sha>/` (unchanged files hardlinked from the live release),
2. link `.env`, `storage` (Laravel) or `public/content/uploads` (WordPress) and `shared_paths` from `~/shared` into it,
3. Laravel: `php artisan optimize` and `php artisan migrate --force` inside the new release; Symfony: `cache:clear`, `assets:install` and `additional_commands`,
4. switch `~/current` to it atomically, then `queue:restart` and `inertia:stop-ssr` (systemd restarts both in the new release),
5. keep `keep_releases` (5) releases, and switch back to the previous one if the health check fails.

nginx passes the resolved path (`$realpath_root`) to PHP-FPM, so new requests use the new release right away.

Switching `releases.enable` doesn't move any data; do it by hand. When enabling it, NixOS writes `.env` to `~/shared` and creates `~/releases` and `~/current -> .`, so the in-place code keeps serving until the first atomic deploy. Before that deploy, copy `storage` (Laravel), `public/content/uploads` (WordPress) and any `shared_paths` into `~/shared` (e.g. `rsync -a ~/storage/ ~/shared/storage/`). Afterwards everything in `~` except `shared`, `releases` and `current` can be removed. When disabling it, move the data back from `~/shared` and deploy again.

Migrations only run forward; a rollback switches the code only. Since the old release runs against the migrated database until the switch (and again after a rollback), migrations must be backwards compatible: add columns/tables in one release, and drop or rename them in a later release, once no deployed code uses them.

Manual rollback on the server: `ln -sfn "$(cat ~/current/.previous)" ~/current.tmp && mv -Tf ~/current.tmp ~/current`, then `artisan queue:restart` for Laravel.

`laravel-deploy.yml` copies the `VITE_*` lines of the server's `.env` into the CI checkout's `.env` before `npm run build`, since Vite inlines them at build time. Set them in the site's `env`/`envSecretsFile` on the server; they take effect with the next deploy.

### Static sites

`services.ts1997.staticSites.<name>` on the server serves `~/current` with nginx. In the site repo, `services.ts1997.staticSite` (devenv) sets up Node.js and `hosts`, and `static-deploy.yml` runs `npm run build` and deploys only `build_dir` (default `dist`) as a release. Nothing is shared between releases.

### npm packages

A package repo enables `services.ts1997.nodejs` (`enable`, `install.enable`, `auth.enable`) in its devenv.nix and commits the `.npmrc` that names its registry. `npm-publish.yml`, called for a tag, runs `npm run build` (`npm_build_script`), sets the version to the tag name and runs `npm publish`. It requires `CI_AGE_KEY`, which provides the npm tokens.

### Symfony sites

`services.ts1997.symfonySites.<name>` on the server serves `~/current/public` with PHP-FPM, where only `index.php` is executable. `.env` (`APP_ENV`/`APP_DEBUG` plus `env` and `envSecretsFile`) is written to `~/shared`, and `sharedDirs` creates directories in `~/shared` for the deploy's `shared_paths`. Database and Redis provisioning isn't supported yet.

In the app repo, `services.ts1997.symfonySite` (devenv) sets `hosts`, PHP (`php.basePackage`/`php.extensions`), Composer and optionally Node.js (`nodejs.enable`). It starts no web server.

```nix
services.ts1997.symfonySite = {
  enable = true;
  php.basePackage = pkgs.php84;
  hosts.production = { host = "46.246.110.79"; siteName = "bravo_packages"; };
};
```

```yaml
jobs:
  deploy:
    uses: TS1997/devops-templates/.github/workflows/symfony-deploy.yml@master
    with:
      domain: https://packages.bravomedia.se
      health_check_path: /packages.json # with the BASIC_AUTH secret
      shared_paths: satis.json var/satis public/dist
    secrets: inherit
```

`symfony-deploy.yml` runs `composer install --no-dev --no-scripts` (and `npm run build` with `build_assets`), rsyncs the app without `.env*` and `var/`, then runs `cache:clear`, `assets:install` and `additional_commands` in the new release before the switch. The server's `.env` is the only env file, since the repo's `.env` isn't deployed, so every variable the app needs must be set in `env`/`envSecretsFile`. `health_check_path` (default `/`) must return 200; sites behind basic auth pass `user:password` as the `BASIC_AUTH` secret.

## Backups and database dumps

On a server, `backup.enable = true` on a `laravelSites`/`wordpressSites` entry adds a nightly restic job to `<services.ts1997.restic.repositoryBase>/<site>`. It backs up `backup.paths` (Laravel: `shared/storage/app`, WordPress: the uploads directory) and, unless `backup.database = false`, a fresh dump of the site's database. On pgsql, `backup.excludeTableData = [ "<table>" ]` leaves those tables' rows out of the dump (their schema is kept), e.g. for large data that can be re-imported. Each site gets two root-only commands:

- `restic-<site>`: restic with the job's repository and credentials, e.g. `restic-<site> snapshots`.
- `db-dump-<site>`: dumps the site's database now and writes it as a gzipped tar to stdout. Installed for every site with a database, also without `backup.enable`. The site's user may also run it with `sudo` (no password, no arguments), but only by its resolved store path: `sudo "$(readlink -f "$(command -v db-dump-<site>)")"`.

The dumps don't lock the site: `mysqldump` runs with `--single-transaction --skip-lock-tables`, and `pg_dump` reads from a snapshot. A schema change (e.g. a migration) that starts during a dump waits for it to finish, so don't pull while deploying migrations.

To pull from a project's devenv shell, set its remote environments:

```nix
services.ts1997.laravelSite.hosts = {
  production = { host = "example.com"; siteName = "example"; };
  staging = { host = "stage.example.com"; siteName = "example_stage"; };
};
```

| Command                                                          | Pulls                                        | Into                                  |
| ---------------------------------------------------------------- | -------------------------------------------- | ------------------------------------- |
| `pull-app-db [ENV=production]`                                   | A fresh database dump                        | `backups/<env>/dump-<UTC timestamp>/` |
| `pull-app-backup [--db-only] [ENV=production] [SNAPSHOT=latest]` | A restic snapshot, or only its database dump | `backups/<env>/<snapshot>/`           |

Both look up `host` and `siteName` for `ENV`. `pull-app-db` connects as the entry's `user` (default `siteName`) and runs `sudo db-dump-<site>`; `pull-app-backup` connects as `root@host`. For other servers use `pull-db [USER@]HOST SITENAME [ENV]` (default user root) and `pull-backup [--db-only] HOST SITENAME [ENV] [SNAPSHOT]` (also available as `nix run github:ts1997/devops-templates#pull-db`/`#pull-backup`). Dumps are named `<database>.<driver>.sql`. In a restored snapshot they are under `var/backup/restic-dumps/<site>/`. `backups/` gets a `.gitignore` so nothing is committed.

## fail2ban

`services.ts1997.fail2ban.enable = true` bans SSH brute force (`sshd`, aggressive mode) and, when nginx runs, scanners and auth failures (`nginx-http-auth`, `nginx-forbidden`, `nginx-limit-req`, `nginx-botsearch`, `nginx-bad-request`). Bans start at 1 hour and double for repeat offenders across all jails, up to a week. Cloudflare's ranges are never banned; add your own with `services.ts1997.fail2ban.ignoreIP`. nginx sees Cloudflare's address for proxied domains, so the nginx jails mostly catch traffic sent straight to the server's IP.
On a monitored host (`services.ts1997.monitoring.node`), current bans, new bans and failures per jail appear on the server dashboard under Diagnostics → fail2ban.

## Shared secrets

The `people` list and `masterPubkey` (the passphrase protected break-glass key `secrets/master.age`) in `nix/lib/master-identity.nix` are the recipients for all team secrets. Deploy repos such as terraflake use them through `devops-templates.lib.masterIdentity` and do the host rekeying themselves.

Shared dev secrets live in `secrets/build-pipeline/tokens.json.age` (a JSON object), managed with agenix-rekey like in terraflake (`nix/lib/agenix-rekey.nix`). In this repo's dev shell (`direnv allow`, or `nix develop`):

```sh
agenix edit secrets/build-pipeline/tokens.json.age   # edit / create
agenix view secrets/build-pipeline/tokens.json.age   # print
agenix update-masterkeys                             # re-encrypt everything to the current list
```

The dev shell sets `AGE_IDENTITY` to the first `~/.ssh/*.pub` key listed in `people` (`select-age-identity`; set `AGE_IDENTITY` yourself to override).

A project exports values from it when entering the devenv shell (decrypted with your `~/.ssh` key, or `$AGE_IDENTITY`, on every shell entry; nothing is written to disk, so run `direnv reload` after the encrypted file changes):

```nix
services.ts1997.tokens.variables = [ "composer_auth:COMPOSER_AUTH" ];
```

App options set these by default:

| Option                 | Exports                                                                        | Default                                        |
| ---------------------- | ------------------------------------------------------------------------------ | ---------------------------------------------- |
| `composer.auth.enable` | `composer_auth` → `COMPOSER_AUTH`                                              | on for Laravel site/package and WordPress      |
| `nodejs.auth.enable`   | `bravo_npm_token` → `BRAVO_NPM_TOKEN`, `ts1997_npm_token` → `TS1997_NPM_TOKEN` | on for Laravel site/package, off for WordPress |

e.g. `services.ts1997.laravelSite.nodejs.auth.enable = false;`. The npm tokens are read by the project's committed `.npmrc`:

```ini
@bravomedia:registry=https://npmregistry.bravomedia.se/
//npmregistry.bravomedia.se/:_authToken=${BRAVO_NPM_TOKEN}
@ts1997:registry=https://npmregistry.ts1997.com/
//npmregistry.ts1997.com/:_authToken=${TS1997_NPM_TOKEN}
```

### Project secrets

A project can keep its own secrets in a committed, encrypted JSON file:

```nix
services.ts1997.tokens = {
  projectFile = "secrets/tokens.json.age"; # relative to the project root
  variables = [ "fontawesome_token:FONTAWESOME_TOKEN" ];
};
```

Run `tokens-edit` in the project's shell to create or edit it. It encrypts to the same recipients as the shared file (`people`, `masterPubkey`, `ciPubkey`); run it again and save after `people` changes.

The project file is deep-merged over the shared file, so the project wins only on identical paths. For example, a project `composer_auth` with another host keeps the shared `packages.bravomedia.se` entry and `COMPOSER_AUTH` contains both:

```json
{
  "composer_auth": {
    "http-basic": { "repo.example.com": { "username": "…", "password": "…" } }
  }
}
```

Use the same key (`composer_auth`) to get this merge. A different key mapped to the same variable replaces it instead.

### CI and terraflake

The shared file is also encrypted to the CI key (`ciPubkey`, GitHub secret `CI_AGE_KEY`):

- `laravel-deploy.yml` / `wordpress-deploy.yml` / `symfony-deploy.yml` / `laravel-publish-types.yml` / `npm-publish.yml`: require `CI_AGE_KEY`. `devenv-setup` then exports the same variables in CI and masks them. There is no separate `AUTH_JSON` secret; `COMPOSER_AUTH` comes from `composer_auth`.
- terraflake: `mkTokenScripts { extraTokensJsonAgeFilePaths = [ devops-templates.lib.sharedTokensFile ]; ... }` merges it with terraflake's own bundle, so `tokenVariablePairs` can use its keys. Its `tokens` script prints `export` lines (the dev shell runs `eval "$(tokens)"`), or with `--github-env` masks the values and appends them to `$GITHUB_ENV` (CI).

After changing `nix/lib/master-identity.nix`, run `agenix update-masterkeys`, push, and run `nix flake update devops-templates` followed by `agenix update-masterkeys && agenix rekey -a` in terraflake.

### OpenTofu outputs in a deploy repo

Nix never reads the OpenTofu state. The deploy repo's root module exposes everything Nix needs in one non-sensitive output (`nix`), and a committed, generated `infrastructure.nix` holds a copy of it:

```nix
infraScripts = devops-templates.lib.mkInfraScripts { inherit pkgs lib; } {
  # Defaults:
  # tofuDir = "opentofu";
  # output = "nix";
  # file = "infrastructure.nix";
};
# -> packages: infra-sync, infra-check, ssh-host, install-skills (see below)
```

Both run `tofu` in `tofuDir`, which must be initialized (`cd opentofu && tofu init`). The backend and provider credentials come from the environment (the dev shell or CI exports them, see `mkTokenScripts`). Run OpenTofu itself directly in `tofuDir`.

- `infra-sync`: runs `tofu plan` on the working tree and writes the output **as it will be after the apply** to `file`. Commit it together with the OpenTofu change; nobody has to apply first. If part of the output is only known after apply (in practice a new or replaced server's IP), it leaves the file alone and lists those values. Then push the OpenTofu change alone, let CI apply it, and run `infra-sync` again.
- `infra-check --plan FILE`: fails with a diff when the committed file differs from the output in a saved plan. Run it in CI's plan job, so a forgotten `infra-sync` stops the run before the apply. Only warns when the plan has values that are known after apply.
- `infra-check`: fails with a diff when the committed file differs from the applied output. Run it in CI after the apply, before deploying.
- `ssh-host --host=HOST [--user=USER] [-- SSH-ARGS...]`: `ssh USER@IP` (default `root`) with `nodes.HOST.ip` from the committed file, e.g. `ssh-host --host=bravomedia -- systemctl status`.

All of them refuse a missing or sensitive output. Plan files contain the variables (secrets), so they only live in a temp dir that is removed on exit.

CI flow (terraflake's `apply-infra-and-deploy.yml`):

```bash
plan -> infra-check --plan -> (approval) apply -> infra-check -> deploy
```

So any change, including changed node data of existing servers, goes in one commit and one CI run. Only a new server takes two rounds: its OpenTofu change first, then `infra-sync` and its NixOS host once CI has applied it.

### Agent skills in a deploy repo

Deploy repos get their agent skills from here, pinned by the deploy repo's `flake.lock`, so `nix flake update devops-templates` installs and updates them. `nix/lib/agent-skills.nix` lists the available skills and the default set: `deploy-repo` (`skills/deploy-repo/`: workflows, safety rules, and when to look in devops-templates or app repos) plus third-party skills from pinned flake inputs (HashiCorp's `terraform-style-guide` and `terraform-test` from `hashicorp-agent-skills`, GitHub's `github-actions-hardening` and `github-actions-efficiency` from `awesome-copilot`).

`mkInfraScripts` already includes `install-skills` with the default skills, so a deploy repo only has to run it in its dev shell's `shellHook`:

```nix
shellHook = ''
  install-skills || echo "install-skills failed" >&2
'';
```

For another set of skills or another directory, use `mkSkillScripts` directly (its `install-skills` overrides the one from `mkInfraScripts` when merged after it):

```nix
devops-templates.lib.mkSkillScripts { inherit pkgs lib; } {
  # Defaults:
  # skills = [ "deploy-repo" "terraform-style-guide" "terraform-test" "github-actions-hardening" "github-actions-efficiency" ];
  # targetDir = ".agents/skills";
};
```

`install-skills` copies the skills into `targetDir`, replaces outdated copies, removes skills that were dropped from the list, and writes `targetDir/.gitignore` for exactly the skills it manages, so the deploy repo needs no gitignore entries and can still commit its own skills next to them. To add a skill for all deploy repos, add it to `agent-skills.nix` (a third-party one as a `flake = false` input); to update the third-party ones, run `nix flake update hashicorp-agent-skills awesome-copilot` here. Repo-specific facts belong in the deploy repo's README: `## Host <name>` sections for host-specific rules and a `## Sites` table (site, host, domain key, app repo), which `deploy-repo` tells agents to read first.
